import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageShader;
import 'dart:ui' show PictureRecorder, TileMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../linux_desktop.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../storyboard_model.dart';
import 'board.dart';
import 'theme.dart';

/// Wunsch, ein bestimmtes Board zu zeigen (z. B. aus dem Rückverweis in einer Idee). Die Shell hört darauf.
final storyboardRequest = ValueNotifier<String?>(null);

/// Zurück-Taste im Storyboard: schließt erst das Bearbeitungsfeld bzw. die Auswahl. true = erledigt.
bool Function()? storyboardBackHandler;

enum _View { board, timeline }

enum _DragKind { pan, card, group, resize, line }

class _Drag {
  _Drag(this.kind, this.id, this.downLocal);
  final _DragKind kind;
  final String? id;
  final Offset downLocal;
  bool moved = false;
  bool released = false;
  String? home;
  Offset panStart = Offset.zero;
  Map<String, Offset> cards = {};
  Map<String, Rect> groups = {};
  List<String> members = [];
}

/// Storyboard: Karten frei verschieben, mit farbigen Linien verbinden, mit Abschnitten umranden.
class StoryboardPage extends StatefulWidget {
  const StoryboardPage({super.key, required this.boardId, required this.onBoard});
  final String? boardId;
  final ValueChanged<String?> onBoard;

  @override
  State<StoryboardPage> createState() => _StoryboardPageState();
}

class _StoryboardPageState extends State<StoryboardPage> {
  _View view = _View.board;
  double zoom = 0.8;
  Offset pan = const Offset(24, 40);
  bool connect = false;
  bool multi = false;
  String? from;
  int color = categoryColors.first;
  final Set<String> sel = {};
  String? selLine, selGroup, resist;
  _Drag? drag;
  Size canvasSize = const Size(900, 600);
  final Map<int, Offset> pointers = {};
  double? pinchDist, pinchZoom;
  Offset? pinchMid, pinchPan;
  String? shownId;
  final Map<String, ({Offset pan, double zoom})> views = {};
  String? lastTapId;
  DateTime lastTap = DateTime(2000);
  final focus = FocusNode();
  String? _shownBoard;

  /// Handy: Bearbeitungsfeld nur auf Wunsch (Doppeltipp auf Notiz, Stift-Knopf, Linie oder Abschnitt antippen).
  bool panelOpen = false;

  /// Zeichnet nur die Fläche neu (beim Ziehen und Zoomen), nicht Werkzeugleiste und Seitenleiste.
  final _tick = ValueNotifier<int>(0);
  Timer? _tickTimer;
  DateTime _lastTick = DateTime(2000);

  void _redraw() {
    // Ohne Grafikkarte höchstens 30 Bilder pro Sekunde beim Ziehen: halbiert die Last, bleibt flüssig.
    if (!_softwareRendering) {
      _tick.value++;
      return;
    }
    if (_tickTimer?.isActive ?? false) return;
    final wait = const Duration(milliseconds: 33) - DateTime.now().difference(_lastTick);
    if (wait <= Duration.zero) {
      _lastTick = DateTime.now();
      _tick.value++;
    } else {
      _tickTimer = Timer(wait, () {
        if (!mounted) return;
        _lastTick = DateTime.now();
        _tick.value++;
      });
    }
  }

  bool get _softwareRendering => LinuxDesktop.softwareRendering;

  /// Fertige Karten-Widgets: unveränderte Karten werden beim Ziehen nicht neu aufgebaut.
  final Map<String, (Object, Widget)> _cardCache = {};

  AppStore? _store;

  // ---- Schnelles Zeichnen beim Verschieben ----
  // Ohne Grafikkarte (Software-Zeichnen) ist jedes neu gezeichnete Board teuer. Während des
  // Verschiebens/Zoomens wird das Board deshalb einmal als Bild festgehalten und nur dieses Bild
  // bewegt. Was gerade gezogen wird (Karten, Abschnitt), bleibt lebendig darüber.
  final _staticKey = GlobalKey();
  ui.Image? _snap;
  Rect _snapRect = Rect.zero; // Bereich des Bildes in Board-Koordinaten
  double _snapZoom = 1;
  bool _fast = false;
  bool _capturePending = false;
  Set<String> _movingCards = const {};
  Set<String> _movingGroups = const {};
  Timer? _wheelEnd;

  void _beginFast({Set<String> cards = const {}, Set<String> groups = const {}}) {
    _fast = true;
    _movingCards = cards;
    _movingGroups = groups;
    _dropSnap();
    _scheduleCapture();
  }

  void _endFast() {
    if (!_fast) return;
    _fast = false;
    _wheelEnd?.cancel();
    _movingCards = const {};
    _movingGroups = const {};
    _dropSnap();
    _redraw();
  }

  void _dropSnap() {
    _snap?.dispose();
    _snap = null;
  }

  /// Nach dem nächsten Bild (ohne die bewegten Teile) das Board festhalten.
  void _scheduleCapture() {
    if (_capturePending) return;
    _capturePending = true;
    _redraw();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _capturePending = false;
      if (!mounted || !_fast) return;
      final ro = _staticKey.currentContext?.findRenderObject();
      if (ro is! _RenderSnapBoundary || ro.debugNeedsPaint) {
        _scheduleCapture();
        return;
      }
      // Sichtbarer Bereich plus einen halben Bildschirm Rand in jede Richtung.
      final view = Offset.zero & ro.size;
      final region = view.inflate(math.max(view.width, view.height) * .5);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final ratio = math.min(dpr, math.sqrt(12e6 / (region.width * region.height)));
      final img = ro.capture(region, ratio);
      if (img == null) return;
      _dropSnap();
      _snap = img;
      _snapZoom = zoom;
      _snapRect = Rect.fromLTRB(
        (region.left - pan.dx) / zoom,
        (region.top - pan.dy) / zoom,
        (region.right - pan.dx) / zoom,
        (region.bottom - pan.dy) / zoom,
      );
      _redraw();
    });
  }

  /// Beim Verschieben/Zoomen: Reicht das festgehaltene Bild nicht mehr, neu festhalten.
  void _checkSnap() {
    if (!_fast || _snap == null) return;
    final view = Rect.fromLTWH(-pan.dx / zoom, -pan.dy / zoom, canvasSize.width / zoom, canvasSize.height / zoom);
    final ratio = zoom / _snapZoom;
    if (!_snapRect.contains(view.topLeft) || !_snapRect.contains(view.bottomRight) || ratio > 1.6 || ratio < .6) {
      _dropSnap();
      _scheduleCapture();
    }
  }

  @override
  void initState() {
    super.initState();
    storyboardBackHandler = _onBack;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_store == null) {
      _store = AppScope.of(context);
      // Solange das Storyboard offen ist, wird nicht automatisch abgeglichen.
      _store!.sync.editorOpened();
    }
  }

  @override
  void dispose() {
    if (storyboardBackHandler == _onBack) storyboardBackHandler = null;
    // Storyboard verlassen: Änderungen speichern, danach wird abgeglichen.
    final store = _store;
    if (store != null) store.commitBoards().whenComplete(store.sync.editorClosed);
    focus.dispose();
    _wheelEnd?.cancel();
    _tickTimer?.cancel();
    _snap?.dispose();
    _tick.dispose();
    super.dispose();
  }

  bool _onBack() {
    if (panelOpen) {
      setState(() => panelOpen = false);
      return true;
    }
    if (sel.isNotEmpty || selLine != null || selGroup != null || connect) {
      setState(() {
        _clearSelection();
        connect = false;
        from = null;
      });
      return true;
    }
    return false;
  }

  /// Merkt eine Änderung vor (gespeichert wird beim Verlassen oder mit „Speichern“).
  void _touch(Board b) {
    final store = AppScope.of(context);
    final wasDirty = store.isBoardDirty(b.id);
    store.touchBoard(b);
    if (!wasDirty && mounted) setState(() {});
  }

  Future<void> _save() async {
    final store = AppScope.of(context);
    await store.commitBoards();
    store.sync.flush();
    if (mounted) setState(() {});
  }

  /// Anderes Board zeigen: vorher das aktuelle speichern.
  Future<void> _switchBoard(String? id) async {
    await AppScope.of(context).commitBoards();
    widget.onBoard(id);
  }

  Board? _board(AppStore store) {
    final boards = store.boards;
    if (boards.isEmpty) return null;
    return store.board(widget.boardId ?? '') ?? boards.first;
  }

  void _clearSelection() {
    sel.clear();
    selLine = null;
    selGroup = null;
  }

  Offset _toCanvas(Offset local) => (local - pan) / zoom;

  // ---- Treffer auf der Fläche (von oben nach unten) ----
  ({_DragKind kind, String? id, bool fold}) _hit(Board b, Offset pos) {
    for (final c in b.cards.reversed) {
      if (!b.isHidden(c) && c.rect.contains(pos)) return (kind: _DragKind.card, id: c.id, fold: false);
    }
    final tol = 9 / zoom;
    for (final l in b.lines.reversed) {
      final seg = _segment(b, l);
      if (seg != null && distanceToSegment(pos, seg.$1, seg.$2) < tol) return (kind: _DragKind.line, id: l.id, fold: false);
    }
    for (final g in b.groups.reversed) {
      if (_foldRect(g).inflate(4 / zoom).contains(pos)) return (kind: _DragKind.group, id: g.id, fold: true);
      if (g.collapsed) {
        if (g.pillRect.contains(pos)) return (kind: _DragKind.group, id: g.id, fold: false);
        continue;
      }
      final handle = Rect.fromLTWH(g.x + g.w - 28, g.y + g.h - 28, 28, 28);
      if (handle.contains(pos)) return (kind: _DragKind.resize, id: g.id, fold: false);
      final tag = Rect.fromLTWH(g.x + 12, g.y - 18, math.min(g.w - 24, 40 + g.title.length * 8.0), 34);
      final band = 16 / zoom;
      final onBorder = g.rect.inflate(band / 2).contains(pos) && !g.rect.deflate(band).contains(pos);
      if (tag.contains(pos) || onBorder) return (kind: _DragKind.group, id: g.id, fold: false);
    }
    return (kind: _DragKind.pan, id: null, fold: false);
  }

  Rect _foldRect(BoardGroup g) => g.collapsed ? Rect.fromLTWH(g.x + 16, g.y + 15, 26, 26) : Rect.fromLTWH(g.x + 22, g.y - 13, 26, 26);

  (Offset, Offset)? _segment(Board b, BoardLine l) {
    final a = b.card(l.from), c = b.card(l.to);
    if (a == null || c == null) return null;
    final ga = b.groupAt(a), gc = b.groupAt(c);
    if (ga != null && ga.collapsed && ga.id == gc?.id) return null;
    final ra = b.visibleRect(a), rc = b.visibleRect(c);
    return (edgePoint(ra, rc.center), edgePoint(rc, ra.center));
  }

  // ---- Zeiger ----
  void _down(PointerDownEvent e, Board b) {
    focus.requestFocus();
    pointers[e.pointer] = e.localPosition;
    if (pointers.length == 2) {
      // Zwei Finger: Zoomen statt Ziehen.
      _endDrag(b, cancel: true);
      final ps = pointers.values.toList();
      pinchDist = (ps[0] - ps[1]).distance;
      _beginFast();
      pinchZoom = zoom;
      pinchMid = (ps[0] + ps[1]) / 2;
      pinchPan = pan;
      return;
    }
    if (pointers.length > 2 || (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton)) return;
    final pos = _toCanvas(e.localPosition);
    final h = _hit(b, pos);
    if (h.fold) {
      final g = b.group(h.id!)!;
      setState(() => g.collapsed = !g.collapsed);
      _touch(b);
      return;
    }
    final d = _Drag(h.kind, h.id, e.localPosition)
      ..panStart = pan
      ..cards = {for (final c in b.cards) c.id: Offset(c.x, c.y)}
      ..groups = {for (final g in b.groups) g.id: g.rect};
    if (h.kind == _DragKind.card) d.home = b.groupAt(b.card(h.id!)!)?.id;
    if (h.kind == _DragKind.group) d.members = b.membersOf(b.group(h.id!)!).map((c) => c.id).toList();
    drag = d;
  }

  void _move(PointerMoveEvent e, Board b) {
    pointers[e.pointer] = e.localPosition;
    if (pointers.length == 2 && pinchDist != null && pinchDist! > 0) {
      final ps = pointers.values.toList();
      final mid = (ps[0] + ps[1]) / 2;
      final z = (pinchZoom! * (ps[0] - ps[1]).distance / pinchDist!).clamp(0.25, 2.5);
      final anchor = (pinchMid! - pinchPan!) / pinchZoom!;
      zoom = z;
      pan = mid - anchor * z;
      _checkSnap();
      _redraw();
      return;
    }
    final d = drag;
    if (d == null) return;
    final screen = e.localPosition - d.downLocal;
    if (!d.moved && screen.distance < 4) return;
    if (!d.moved && d.kind == _DragKind.card && !connect && !sel.contains(d.id)) {
      // Gezogene Karte wird ausgewählt (am PC zeigt die Seitenleiste sie, am Handy bleibt das Feld zu).
      setState(() {
        _clearSelection();
        sel.add(d.id!);
        panelOpen = false;
      });
    }
    if (!d.moved) {
      switch (d.kind) {
        case _DragKind.pan:
          _beginFast();
        case _DragKind.card when !connect:
          final ids = sel.contains(d.id) ? {...sel} : {d.id!};
          _beginFast(cards: ids, groups: {?d.home});
        case _DragKind.group || _DragKind.resize:
          final g = b.group(d.id!)!;
          _beginFast(cards: {for (final c in b.membersOf(g)) c.id}, groups: {g.id});
        default:
          break;
      }
    }
    d.moved = true;
    final delta = screen / zoom;
    void apply() {
      switch (d.kind) {
        case _DragKind.pan:
          pan = d.panStart + screen;
        case _DragKind.card:
          if (connect) return;
          final ids = sel.contains(d.id) ? sel.toList() : [d.id!];
          var off = delta;
          resist = null;
          final home = d.home == null || d.released ? null : b.group(d.home!);
          if (home != null && !home.collapsed) {
            final me = b.card(d.id!)!;
            final wanted = d.cards[me.id]! + delta + Offset(me.size.width / 2, me.size.height / 2);
            final r = resistInGroup(home.rect, me.size, wanted, breakAway: 90 / zoom);
            if (r.released) {
              d.released = true;
            } else if (r.center != wanted) {
              off = delta - (wanted - r.center);
              resist = home.id;
            }
          }
          for (final c in b.cards) {
            if (ids.contains(c.id)) {
              final o = d.cards[c.id]! + off;
              c.x = o.dx;
              c.y = o.dy;
            }
          }
        case _DragKind.group:
          final g = b.group(d.id!)!;
          final r = d.groups[g.id]!;
          g.x = r.left + delta.dx;
          g.y = r.top + delta.dy;
          for (final c in b.cards) {
            if (d.members.contains(c.id)) {
              final o = d.cards[c.id]! + delta;
              c.x = o.dx;
              c.y = o.dy;
            }
          }
        case _DragKind.resize:
          final g = b.group(d.id!)!;
          final r = d.groups[g.id]!;
          g.w = math.max(220, r.width + delta.dx);
          g.h = math.max(160, r.height + delta.dy);
        case _DragKind.line:
          break;
      }
    }

    apply();
    if (d.kind == _DragKind.pan) _checkSnap();
    // Nur die Fläche neu zeichnen (auch der Hinweis „Weiter ziehen …“ steht dort).
    _redraw();
  }

  void _up(PointerEvent e, Board b) {
    pointers.remove(e.pointer);
    if (pointers.length < 2) pinchDist = null;
    _endDrag(b);
  }

  void _endDrag(Board b, {bool cancel = false}) {
    final d = drag;
    drag = null;
    if (pointers.length < 2 && _wheelEnd?.isActive != true) _endFast();
    if (d == null) return;
    final store = AppScope.of(context);
    if (resist != null) {
      resist = null;
      _redraw();
    }
    if (cancel) return;
    if (d.moved) {
      // Einrasten: alles landet auf einem 20er-Raster und steht so sauber in Reihe.
      setState(() {
        switch (d.kind) {
          case _DragKind.card:
            final ids = sel.contains(d.id) ? sel : {d.id};
            for (final c in b.cards.where((c) => ids.contains(c.id))) {
              c.x = snapToGrid(c.x);
              c.y = snapToGrid(c.y);
            }
          case _DragKind.group:
            final g = b.group(d.id!)!;
            final ox = snapToGrid(g.x) - g.x, oy = snapToGrid(g.y) - g.y;
            g.x += ox;
            g.y += oy;
            for (final c in b.cards.where((c) => d.members.contains(c.id))) {
              c.x += ox;
              c.y += oy;
            }
          case _DragKind.resize:
            final g = b.group(d.id!)!;
            g.w = snapToGrid(g.w);
            g.h = snapToGrid(g.h);
          case _DragKind.pan || _DragKind.line:
            break;
        }
      });
      if (d.kind != _DragKind.pan) _touch(b);
      return;
    }
    _tap(d, b, store);
  }

  void _tap(_Drag d, Board b, AppStore store) {
    final now = DateTime.now();
    final double = d.id != null && d.id == lastTapId && now.difference(lastTap) < const Duration(milliseconds: 350);
    lastTapId = d.id;
    lastTap = now;
    setState(() {
      switch (d.kind) {
        case _DragKind.pan:
          _clearSelection();
          from = null;
          panelOpen = false;
        case _DragKind.card:
          if (connect) {
            if (from == null || from == d.id) {
              from = from == d.id ? null : d.id;
              return;
            }
            final l = BoardLine(id: store.newId(), from: from!, to: d.id!, color: color);
            b.lines.add(l);
            from = null;
            _clearSelection();
            selLine = l.id;
            _touch(b);
            return;
          }
          final shift = HardwareKeyboard.instance.isShiftPressed || multi;
          selLine = null;
          selGroup = null;
          if (shift) {
            if (!sel.remove(d.id)) sel.add(d.id!);
          } else {
            sel
              ..clear()
              ..add(d.id!);
          }
          final c = b.card(d.id!);
          // Einfaches Antippen wählt nur aus. Doppeltipp öffnet: Idee als Seite, Notiz im Bearbeitungsfeld.
          panelOpen = double && c != null && c.kind == CardKind.note;
          if (double && c != null && c.kind == CardKind.idea && c.entryId != null) {
            final entry = store.entry(c.entryId!);
            if (entry != null) WidgetsBinding.instance.addPostFrameCallback((_) => openEntry(context, entry));
          }
        case _DragKind.group || _DragKind.resize:
          _clearSelection();
          selGroup = d.id;
          panelOpen = true;
        case _DragKind.line:
          _clearSelection();
          selLine = d.id;
          panelOpen = true;
      }
    });
  }

  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isShiftPressed) {
      pan -= Offset(e.scrollDelta.dy, e.scrollDelta.dx);
    } else {
      final anchor = _toCanvas(e.localPosition);
      zoom = (zoom * math.pow(0.999, e.scrollDelta.dy)).clamp(0.25, 2.5).toDouble();
      pan = e.localPosition - anchor * zoom;
    }
    // Mausrad: schnell zeichnen, bis es kurz still ist.
    if (!_fast) _beginFast();
    _wheelEnd?.cancel();
    _wheelEnd = Timer(const Duration(milliseconds: 250), () {
      if (drag == null && pointers.length < 2) _endFast();
    });
    _checkSnap();
    _redraw();
  }

  void _zoomBy(double f) => setState(() {
    final c = Offset(canvasSize.width / 2, canvasSize.height / 2);
    final anchor = _toCanvas(c);
    zoom = (zoom * f).clamp(0.25, 2.5);
    pan = c - anchor * zoom;
  });

  void _fit(Board b) {
    final rects = [
      for (final g in b.groups) g.shownRect,
      for (final c in b.cards)
        if (!b.isHidden(c)) c.rect,
    ];
    if (rects.isEmpty) {
      setState(() {
        zoom = 0.8;
        pan = const Offset(24, 40);
      });
      return;
    }
    var r = rects.first;
    for (final x in rects.skip(1)) {
      r = r.expandToInclude(x);
    }
    r = r.inflate(40);
    setState(() {
      zoom = math.min(canvasSize.width / r.width, canvasSize.height / r.height).clamp(0.25, 1.2);
      pan = Offset(canvasSize.width / 2, canvasSize.height / 2) - r.center * zoom;
    });
  }

  Offset get _center => _toCanvas(Offset(canvasSize.width / 2, canvasSize.height / 2));

  // ---- Aktionen ----
  Future<void> _addIdeas(Board b) async {
    final store = AppScope.of(context);
    final onBoard = b.cards.map((c) => c.entryId).whereType<String>().toSet();
    final picked = await showDialog<Entry>(
      context: context,
      builder: (_) => _IdeaPicker(exclude: onBoard),
    );
    if (picked == null) return;
    final c = _center;
    final card = BoardCard(id: store.newId(), kind: CardKind.idea, entryId: picked.id, x: snapToGrid(c.dx - 100), y: snapToGrid(c.dy - 56));
    setState(() {
      b.cards.add(card);
      _clearSelection();
      sel.add(card.id);
    });
    _touch(b);
  }

  Future<void> _addNote(Board b) async {
    final store = AppScope.of(context);
    final c = _center;
    final card = BoardCard(id: store.newId(), kind: CardKind.note, text: 'Neue Notiz', x: snapToGrid(c.dx - 95), y: snapToGrid(c.dy - 48));
    setState(() {
      b.cards.add(card);
      _clearSelection();
      sel.add(card.id);
    });
    _touch(b);
  }

  Future<void> _makeGroup(Board b) async {
    final cs = b.cards.where((c) => sel.contains(c.id)).toList();
    if (cs.length < 2) return;
    var r = cs.first.rect;
    for (final c in cs.skip(1)) {
      r = r.expandToInclude(c.rect);
    }
    r = r.inflate(40);
    final g = BoardGroup(
      id: AppScope.of(context).newId(),
      x: snapToGrid(r.left),
      y: snapToGrid(r.top),
      w: snapToGrid(r.width),
      h: snapToGrid(r.height),
      color: color,
    );
    setState(() {
      b.groups.add(g);
      _clearSelection();
      selGroup = g.id;
    });
    _touch(b);
  }

  /// Leeren Abschnitt anlegen (ohne vorher Karten zu markieren).
  void _addGroup(Board b) {
    final c = _center;
    final g = BoardGroup(
      id: AppScope.of(context).newId(),
      x: snapToGrid(c.dx - 220),
      y: snapToGrid(c.dy - 150),
      w: 440,
      h: 300,
      color: color,
    );
    setState(() {
      b.groups.add(g);
      _clearSelection();
      selGroup = g.id;
      panelOpen = true;
    });
    _touch(b);
  }

  Future<void> _deleteSelection(Board b) async {
    if (sel.isEmpty && selLine == null && selGroup == null) return;
    setState(() {
      b.cards.removeWhere((c) => sel.contains(c.id));
      b.lines.removeWhere((l) => l.id == selLine || sel.contains(l.from) || sel.contains(l.to));
      b.groups.removeWhere((g) => g.id == selGroup);
      _clearSelection();
      panelOpen = false;
    });
    _touch(b);
  }

  KeyEventResult _key(FocusNode _, KeyEvent e, Board b) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.delete) {
      _deleteSelection(b);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.keyS && HardwareKeyboard.instance.isControlPressed) {
      _save();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      setState(() {
        connect = false;
        from = null;
        _clearSelection();
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final b = _board(store);
    if (b == null) return _EmptyBoards(onCreated: (id) => widget.onBoard(id));
    if (_shownBoard != b.id) {
      _shownBoard = b.id;
      _clearSelection();
      connect = false;
      from = null;
      panelOpen = false;
      _cardCache.clear();
    }
    // Ausgewähltes, das es nicht mehr gibt (z. B. nach dem Abgleich), vergessen.
    sel.removeWhere((id) => b.card(id) == null);
    if (selLine != null && b.lines.every((l) => l.id != selLine)) selLine = null;
    if (selGroup != null && b.group(selGroup!) == null) selGroup = null;

    final wide = MediaQuery.sizeOf(context).width >= 900;
    if (sel.isEmpty && selLine == null && selGroup == null) panelOpen = false;
    final panel = wide || panelOpen ? _panel(b, store) : null;
    final content = view == _View.board
        ? _canvas(b, store, p, wide)
        : _TimelineView(
            board: b,
            selected: sel,
            onPick: (id) => setState(() {
              _clearSelection();
              sel.add(id);
            }),
          );

    return Scaffold(
      backgroundColor: p.ground,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _toolbar(b, store, p, wide),
          Divider(height: 1, color: p.line),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: content),
                      if (panel != null)
                        Container(
                          width: 300,
                          decoration: BoxDecoration(
                            color: p.card,
                            border: Border(left: BorderSide(color: p.line)),
                          ),
                          child: panel,
                        ),
                    ],
                  )
                : Stack(
                    children: [
                      Positioned.fill(child: content),
                      if (panel != null)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 8,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .45),
                            child: Material(
                              color: p.card,
                              elevation: 6,
                              borderRadius: BorderRadius.circular(16),
                              clipBehavior: Clip.antiAlias,
                              child: panel,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(Board b, AppStore store, Palette p, bool wide) {
    final isBoard = view == _View.board;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 24 : 12, 14, wide ? 24 : 12, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _BoardMenu(board: b, onBoard: _switchBoard),
          _SaveButton(dirty: store.isBoardDirty(b.id), compact: !wide, onSave: _save),
          SegmentedButton<_View>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _View.board,
                tooltip: wide ? null : 'Board',
                label: wide ? const Text('Board') : null,
                icon: const Icon(Icons.dashboard_customize_outlined, size: 18),
              ),
              ButtonSegment(
                value: _View.timeline,
                tooltip: wide ? null : 'Zeitleiste',
                label: wide ? const Text('Zeitleiste') : null,
                icon: const Icon(Icons.view_timeline_outlined, size: 18),
              ),
            ],
            selected: {view},
            onSelectionChanged: (v) => setState(() {
              view = v.first;
              connect = false;
              from = null;
            }),
          ),
          if (isBoard && !wide) ..._compactTools(b, p),
          if (isBoard && wide) ...[
            OutlinedButton.icon(onPressed: () => _addIdeas(b), icon: const Icon(Icons.add, size: 18), label: const Text('Idee')),
            OutlinedButton.icon(
              onPressed: () => _addNote(b),
              icon: const Icon(Icons.sticky_note_2_outlined, size: 18),
              label: const Text('Notiz'),
            ),
            connect
                ? FilledButton.icon(
                    onPressed: () => setState(() {
                      connect = false;
                      from = null;
                    }),
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Verbinden beenden'),
                  )
                : OutlinedButton.icon(
                    onPressed: () => setState(() {
                      connect = true;
                      _clearSelection();
                    }),
                    icon: const Icon(Icons.timeline, size: 18),
                    label: const Text('Verbinden'),
                  ),
            OutlinedButton.icon(
              onPressed: sel.length >= 2 ? () => _makeGroup(b) : null,
              icon: const Icon(Icons.crop_free, size: 18),
              label: const Text('Umranden'),
            ),
            OutlinedButton.icon(
              onPressed: () => _addGroup(b),
              icon: const Icon(Icons.add_box_outlined, size: 18),
              label: const Text('Abschnitt'),
            ),
            IconButton(
              tooltip: multi ? 'Mehrfachauswahl aus' : 'Mehrere Karten auswählen (am PC auch mit Umschalt)',
              isSelected: multi,
              onPressed: () => setState(() => multi = !multi),
              icon: const Icon(Icons.library_add_check_outlined),
              selectedIcon: Icon(Icons.library_add_check, color: p.accent),
            ),
            _Swatches(selected: color, onPick: (c) => setState(() => color = c), size: 24),
            const SizedBox(width: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: 'Verkleinern', onPressed: () => _zoomBy(1 / 1.2), icon: const Icon(Icons.remove)),
                SizedBox(
                  width: 48,
                  child: ValueListenableBuilder(
                    valueListenable: _tick,
                    builder: (_, _, _) => Text(
                      '${(zoom * 100).round()} %',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: p.muted),
                    ),
                  ),
                ),
                IconButton(tooltip: 'Vergrößern', onPressed: () => _zoomBy(1.2), icon: const Icon(Icons.add)),
                IconButton(tooltip: 'Alles zeigen', onPressed: () => _fit(b), icon: const Icon(Icons.fit_screen_outlined)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Handy: nur Symbole, Farbe als Knopf mit Auswahl, Zoomen mit zwei Fingern.
  List<Widget> _compactTools(Board b, Palette p) => [
    IconButton.outlined(tooltip: 'Idee hinzufügen', onPressed: () => _addIdeas(b), icon: const Icon(Icons.add)),
    IconButton.outlined(tooltip: 'Notiz hinzufügen', onPressed: () => _addNote(b), icon: const Icon(Icons.sticky_note_2_outlined)),
    connect
        ? IconButton.filled(
            tooltip: 'Verbinden beenden',
            onPressed: () => setState(() {
              connect = false;
              from = null;
            }),
            icon: const Icon(Icons.check),
          )
        : IconButton.outlined(
            tooltip: 'Verbinden',
            onPressed: () => setState(() {
              connect = true;
              _clearSelection();
            }),
            icon: const Icon(Icons.timeline),
          ),
    IconButton.outlined(tooltip: 'Umranden', onPressed: sel.length >= 2 ? () => _makeGroup(b) : null, icon: const Icon(Icons.crop_free)),
    IconButton.outlined(tooltip: 'Leeren Abschnitt anlegen', onPressed: () => _addGroup(b), icon: const Icon(Icons.add_box_outlined)),
    IconButton(
      tooltip: multi ? 'Mehrfachauswahl aus' : 'Mehrere Karten auswählen',
      isSelected: multi,
      onPressed: () => setState(() => multi = !multi),
      icon: const Icon(Icons.library_add_check_outlined),
      selectedIcon: Icon(Icons.library_add_check, color: p.accent),
    ),
    IconButton(
      tooltip: 'Farbe für neue Linien und Abschnitte',
      onPressed: () => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Farbe'),
          content: _Swatches(
            selected: color,
            onPick: (c) {
              setState(() => color = c);
              Navigator.pop(ctx);
            },
            size: 40,
          ),
        ),
      ),
      icon: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: p.category(color),
          shape: BoxShape.circle,
          border: Border.all(color: p.line, width: 2),
        ),
      ),
    ),
    IconButton(tooltip: 'Alles zeigen', onPressed: () => _fit(b), icon: const Icon(Icons.fit_screen_outlined)),
  ];

  String _hint(Board b) {
    final resistG = resist == null ? null : b.group(resist!);
    return resistG != null
        ? 'Weiter ziehen, um die Karte aus „${resistG.title}“ herauszunehmen.'
        : connect
        ? (from == null ? 'Verbinden: erste Karte antippen.' : 'Jetzt die zweite Karte antippen.')
        : sel.length > 1
        ? '${sel.length} Karten markiert: „Umranden“ fasst sie zu einem Abschnitt zusammen.'
        : b.cards.isEmpty && b.groups.isEmpty
        ? 'Leg mit „Idee“ oder „Notiz“ die ersten Karten an.'
        : canvasSize.width < 600
        ? 'Ziehen verschiebt · Doppeltipp öffnet · zwei Finger zoomen'
        : 'Ziehen verschiebt · Doppelklick öffnet die Idee · Mausrad zoomt · ▾ klappt einen Abschnitt ein';
  }

  Widget _canvas(Board b, AppStore store, Palette p, bool wide) {
    return Focus(
      focusNode: focus,
      onKeyEvent: (n, e) => _key(n, e, b),
      child: LayoutBuilder(
        builder: (context, box) {
          canvasSize = box.biggest;
          if (shownId != b.id) {
            // Jedes Board merkt sich Ausschnitt und Zoom; beim ersten Öffnen wird alles gezeigt.
            if (shownId != null) views[shownId!] = (pan: pan, zoom: zoom);
            shownId = b.id;
            final v = views[b.id];
            if (v != null) {
              pan = v.pan;
              zoom = v.zoom;
            } else {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _fit(b);
              });
            }
          }
          // Handy: Stift-Knopf öffnet das Bearbeitungsfeld der ausgewählten Karte.
          final editButton = !wide && !panelOpen && sel.length == 1 && !connect;
          return ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _down(e, b),
                    onPointerMove: (e) => _move(e, b),
                    onPointerUp: (e) => _up(e, b),
                    onPointerCancel: (e) => _up(e, b),
                    onPointerSignal: _wheel,
                    child: MouseRegion(
                      cursor: connect ? SystemMouseCursors.precise : SystemMouseCursors.basic,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: RepaintBoundary(child: CustomPaint(painter: _DotsPainter(this, p.line))),
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: ValueListenableBuilder(
                                valueListenable: _tick,
                                builder: (context, _, _) => _content(b, store, p),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            bottom: 12,
                            right: editButton ? 72 : 12,
                            child: IgnorePointer(
                              child: Align(
                                alignment: Alignment.bottomLeft,
                                child: ValueListenableBuilder(
                                  valueListenable: _tick,
                                  builder: (context, _, _) => Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: p.card.withValues(alpha: .92),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: p.line),
                                    ),
                                    child: Text(_hint(b), style: TextStyle(fontSize: 13, color: p.muted)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Außerhalb der Fläche, damit das Antippen nicht gleichzeitig die Auswahl aufhebt.
                if (editButton)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: FloatingActionButton.small(
                      heroTag: null,
                      tooltip: 'Karte bearbeiten',
                      onPressed: () => setState(() => panelOpen = true),
                      child: const Icon(Icons.edit_outlined),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _content(Board b, AppStore store, Palette p) {
    final parts = _layer(b, store, p);
    final m = Matrix4.identity()
      ..translateByDouble(pan.dx, pan.dy, 0, 1)
      ..scaleByDouble(zoom, zoom, 1, 1);
    Widget layer(List<Widget> children) => Transform(
      transform: m,
      child: Stack(clipBehavior: Clip.none, children: children),
    );
    final snap = _snap;
    final staticPart = snap != null
        ? Transform(
            transform: m,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fromRect(
                  rect: _snapRect,
                  child: RawImage(image: snap, fit: BoxFit.fill, filterQuality: FilterQuality.low),
                ),
              ],
            ),
          )
        : _SnapBoundary(key: _staticKey, child: layer(parts.static));
    return Stack(
      fit: StackFit.expand,
      children: [
        if (parts.lower.isNotEmpty) layer(parts.lower),
        staticPart,
        if (parts.upper.isNotEmpty) layer(parts.upper),
      ],
    );
  }

  /// Bestandteile der Fläche: [lower] bewegte Abschnitte, [static] alles Ruhende, [upper] bewegte
  /// Karten und ihre Linien. Ohne Ziehen liegt alles in [static].
  ({List<Widget> lower, List<Widget> static, List<Widget> upper}) _layer(Board b, AppStore store, Palette p) {
    // Einmal pro Bild ausrechnen, in welchem Abschnitt jede Karte liegt (statt für jede Karte und
    // jeden Abschnitt immer wieder alle durchzugehen).
    final groupOf = <String, BoardGroup?>{for (final c in b.cards) c.id: b.groupAt(c)};
    final cardById = {for (final c in b.cards) c.id: c};
    final counts = <String, int>{};
    for (final g in groupOf.values) {
      if (g != null) counts[g.id] = (counts[g.id] ?? 0) + 1;
    }
    Rect visible(BoardCard c) {
      final g = groupOf[c.id];
      return g != null && g.collapsed ? g.pillRect : c.rect;
    }

    final lower = <Widget>[], out = <Widget>[], upper = <Widget>[];
    for (final g in b.groups) {
      (_movingGroups.contains(g.id) ? lower : out).add(
        _GroupView(group: g, selected: selGroup == g.id, resisting: resist == g.id, count: counts[g.id] ?? 0),
      );
    }
    final segments = <(BoardLine, Offset, Offset)>[], movingSegments = <(BoardLine, Offset, Offset)>[];
    for (final l in b.lines) {
      final a = cardById[l.from], c = cardById[l.to];
      if (a == null || c == null) continue;
      final ga = groupOf[a.id], gc = groupOf[c.id];
      if (ga != null && ga.collapsed && ga.id == gc?.id) continue;
      final ra = visible(a), rc = visible(c);
      final moving = _movingCards.contains(a.id) || _movingCards.contains(c.id);
      (moving ? movingSegments : segments).add((l, edgePoint(ra, rc.center), edgePoint(rc, ra.center)));
    }
    out.add(
      Positioned(
        left: 0,
        top: 0,
        child: CustomPaint(size: Size.zero, painter: _LinesPainter(segments, selLine, p)),
      ),
    );
    if (movingSegments.isNotEmpty) {
      upper.add(
        Positioned(
          left: 0,
          top: 0,
          child: CustomPaint(size: Size.zero, painter: _LinesPainter(movingSegments, selLine, p)),
        ),
      );
    }
    for (final (l, a, c) in [...segments, ...movingSegments]) {
      if (l.label.trim().isEmpty) continue;
      final col = p.category(l.color);
      final mid = (a + c) / 2;
      (movingSegments.any((x) => x.$1 == l) ? upper : out).add(
        Positioned(
          left: mid.dx,
          top: mid.dy,
          child: FractionalTranslation(
            translation: const Offset(-.5, -.5),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: p.ground,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: col, width: 1.5),
              ),
              child: Text(
                l.label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: col),
              ),
            ),
          ),
        ),
      );
    }
    final seen = <String>{};
    for (final c in b.cards) {
      final g = groupOf[c.id];
      if (g != null && g.collapsed) continue;
      seen.add(c.id);
      final groupColor = g == null ? null : p.category(g.color);
      final selected = sel.contains(c.id);
      final connectFrom = from == c.id;
      // Unveränderte Karten behalten ihr fertiges Widget (und ihr fertiges Bild): Beim Ziehen
      // wird so nur die bewegte Karte neu aufgebaut.
      final signature = (store.version, c.kind, c.text, c.entryId, c.size, groupColor, selected, connectFrom, p.dark);
      final cached = _cardCache[c.id];
      final Widget child;
      if (cached != null && cached.$1 == signature) {
        child = cached.$2;
      } else {
        child = RepaintBoundary(
          key: ValueKey(c.id),
          child: _CardView(card: c, groupColor: groupColor, selected: selected, connectFrom: connectFrom),
        );
        _cardCache[c.id] = (signature, child);
      }
      (_movingCards.contains(c.id) ? upper : out).add(Positioned(left: c.x, top: c.y, child: child));
    }
    _cardCache.removeWhere((id, _) => !seen.contains(id));
    return (lower: lower, static: out, upper: upper);
  }

  Widget? _panel(Board b, AppStore store) {
    if (sel.length > 1) {
      return _PanelFrame(
        children: [
          Text('${sel.length} Karten markiert', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          FilledButton.icon(onPressed: () => _makeGroup(b), icon: const Icon(Icons.crop_free), label: const Text('Umranden')),
          OutlinedButton(onPressed: () => _deleteSelection(b), child: const Text('Alle vom Board nehmen')),
        ],
      );
    }
    final card = sel.length == 1 ? b.card(sel.first) : null;
    if (card != null) {
      return _CardPanel(
        key: ValueKey(card.id),
        board: b,
        card: card,
        onBoard: _switchBoard,
        onRemove: () => _deleteSelection(b),
        onChanged: () => setState(() {}),
      );
    }
    final line = selLine == null ? null : b.lines.where((l) => l.id == selLine).firstOrNull;
    if (line != null) {
      return _LinePanel(
        key: ValueKey(line.id),
        board: b,
        line: line,
        onRemove: () => _deleteSelection(b),
        onChanged: () => setState(() {}),
      );
    }
    final group = selGroup == null ? null : b.group(selGroup!);
    if (group != null) {
      return _GroupPanel(
        key: ValueKey(group.id),
        board: b,
        group: group,
        onRemove: () => _deleteSelection(b),
        onChanged: () => setState(() {}),
      );
    }
    return null;
  }
}

// ---- Board-Auswahl, Anlegen, Umbenennen, Löschen ----
class _BoardMenu extends StatelessWidget {
  const _BoardMenu({required this.board, required this.onBoard});
  final Board board;
  final ValueChanged<String?> onBoard;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    return PopupMenuButton<String>(
      tooltip: 'Board wechseln',
      onSelected: (v) async {
        switch (v) {
          case '+new':
            final id = await showNewBoardDialog(context);
            if (id != null) onBoard(id);
          case '+rename':
            final name = await _askName(context, 'Board umbenennen', board.name);
            if (name != null && name.trim().isNotEmpty) {
              board.name = name.trim();
              await store.saveBoard(board);
            }
          case '+delete':
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text('„${board.name}“ löschen?'),
                content: const Text('Das Board mit seinen Linien und Abschnitten wird gelöscht. Die Ideen selbst bleiben erhalten.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
                ],
              ),
            );
            if (ok == true) {
              await store.deleteBoard(board);
              onBoard(null);
            }
          default:
            onBoard(v);
        }
      },
      itemBuilder: (_) => [
        for (final x in store.boards)
          PopupMenuItem(
            value: x.id,
            child: Row(
              children: [
                Icon(x.id == board.id ? Icons.check : Icons.dashboard_customize_outlined, size: 18),
                const SizedBox(width: 10),
                Flexible(child: Text(x.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: '+new', child: Text('Neues Board …')),
        const PopupMenuItem(value: '+rename', child: Text('Umbenennen …')),
        const PopupMenuItem(value: '+delete', child: Text('Board löschen …')),
      ],
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                board.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: p.ink),
              ),
            ),
            Icon(Icons.expand_more, color: p.muted),
          ],
        ),
      ),
    );
  }
}

Future<String?> _askName(BuildContext context, String title, String initial) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Speichern')),
      ],
    ),
  );
}

/// „Neues Board“ mit Name und Vorlage. Gibt die ID des neuen Boards zurück.
Future<String?> showNewBoardDialog(BuildContext context) async {
  final store = AppScope.of(context);
  final ctrl = TextEditingController(text: store.boards.isEmpty ? 'Hauptstory' : '');
  var tpl = BoardTemplate.threeActs;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setLocal) {
        final p = Palette.of(c);
        return AlertDialog(
          title: const Text('Neues Board'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: 'Name', hintText: 'z. B. Hauptstory'),
                  ),
                  const SizedBox(height: 16),
                  Text('Vorlage', style: TextStyle(fontSize: 13, color: p.muted)),
                  const SizedBox(height: 8),
                  for (final t in BoardTemplate.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: p.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: t == tpl ? p.accent : p.line, width: 2),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setLocal(() => tpl = t),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.label,
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink),
                                ),
                                Text(t.description, style: TextStyle(fontSize: 13, color: p.muted)),
                                if (t != BoardTemplate.empty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 4,
                                    runSpacing: 4,
                                    children: [
                                      for (final g in templateGroups(t, categoryColors, () => ''))
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(color: p.category(g.color), borderRadius: BorderRadius.circular(99)),
                                          child: Text(
                                            g.title,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: p.dark ? Colors.black : Colors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Anlegen')),
          ],
        );
      },
    ),
  );
  if (ok != true) return null;
  final b = await store.createBoard(ctrl.text, tpl);
  return b.id;
}

class _EmptyBoards extends StatelessWidget {
  const _EmptyBoards({required this.onCreated});
  final ValueChanged<String> onCreated;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      backgroundColor: p.ground,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.dashboard_customize_outlined, size: 48, color: p.accent),
                const SizedBox(height: 12),
                Text(
                  'Storyboard',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: p.ink),
                ),
                const SizedBox(height: 8),
                Text(
                  'Leg Ideen als Karten auf eine freie Fläche, verbinde sie mit farbigen Linien und fasse Szenen in Abschnitten zusammen.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: p.muted),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () async {
                    final id = await showNewBoardDialog(context);
                    if (id != null) onCreated(id);
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Erstes Board anlegen'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---- Darstellung auf der Fläche ----
class _GroupView extends StatelessWidget {
  const _GroupView({required this.group, required this.selected, required this.resisting, required this.count});
  final BoardGroup group;
  final bool selected, resisting;
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final g = group;
    final col = p.category(g.color);
    final onCol = p.dark ? Colors.black : Colors.white;
    final tag = Container(
      padding: const EdgeInsets.fromLTRB(4, 3, 12, 3),
      decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 22, height: 22, child: Icon(g.collapsed ? Icons.chevron_right : Icons.expand_more, size: 18, color: onCol)),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: math.max(60, (g.collapsed ? BoardGroup.pillSize.width : g.w) - 70)),
            child: Text(
              g.collapsed ? '${g.title} ($count)' : g.title,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: onCol),
            ),
          ),
        ],
      ),
    );
    if (g.collapsed) {
      final r = g.pillRect;
      return Positioned(
        left: r.left,
        top: r.top,
        width: r.width,
        height: r.height,
        child: Container(
          decoration: BoxDecoration(
            color: col.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: col, width: selected ? 4 : 2.5),
          ),
          padding: const EdgeInsets.only(left: 12),
          alignment: Alignment.centerLeft,
          child: tag,
        ),
      );
    }
    return Positioned(
      left: g.x,
      top: g.y,
      width: g.w,
      height: g.h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _FramePainter(col, selected || resisting ? 4 : 2.5, resisting, col.withValues(alpha: resisting ? .12 : .05)),
            ),
          ),
          Positioned(left: 18, top: -16, child: tag),
          Positioned(
            right: 7,
            bottom: 7,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(color: col, width: 3),
                  bottom: BorderSide(color: col, width: 3),
                ),
                borderRadius: const BorderRadius.only(bottomRight: Radius.circular(8)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.color, this.width, this.dashed, this.fill);
  final Color color, fill;
  final double width;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(26));
    canvas.drawRRect(rr, Paint()..color = fill);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final path = Path()..addRRect(rr.deflate(width / 2));
    if (!dashed) {
      canvas.drawPath(path, stroke);
      return;
    }
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 18) {
        canvas.drawPath(m.extractPath(d, math.min(d + 10, m.length)), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_FramePainter o) => o.color != color || o.width != width || o.dashed != dashed || o.fill != fill;
}

class _CardView extends StatelessWidget {
  const _CardView({required this.card, required this.groupColor, required this.selected, required this.connectFrom});
  final BoardCard card;
  final Color? groupColor;
  final bool selected, connectFrom;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final c = card;
    final note = c.kind == CardKind.note;
    final entry = c.entryId == null ? null : store.entry(c.entryId!);
    final missing = !note && (entry == null || entry.deleted);
    final noteBg = p.dark ? const Color(0xFF3A3218) : const Color(0xFFFEF3C7);
    final noteInk = p.dark ? const Color(0xFFFDE68A) : const Color(0xFF3D2F10);
    final border = groupColor ?? (note ? (p.dark ? const Color(0xFF5C4D1E) : const Color(0xFFF5D98A)) : p.line);
    Widget body;
    if (note) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Notiz',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: noteInk.withValues(alpha: .75)),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Text(
              c.text,
              overflow: TextOverflow.fade,
              style: TextStyle(fontSize: 13, height: 1.35, color: noteInk),
            ),
          ),
        ],
      );
    } else if (missing) {
      body = Center(
        child: Text('Idee wurde gelöscht', style: TextStyle(fontSize: 13, color: p.muted)),
      );
    } else {
      final cat = store.category(entry!.categoryId);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cat != null) CategoryChip(name: cat.name, color: p.category(cat.color)),
          const SizedBox(height: 6),
          Text(
            entry.title.isEmpty ? 'Ohne Titel' : entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.25,
              color: p.ink,
              decoration: entry.done ? TextDecoration.lineThrough : null,
              decorationColor: p.muted,
            ),
          ),
          const Spacer(),
          if (entry.tags.isNotEmpty)
            ClipRect(
              child: Wrap(spacing: 4, runSpacing: 4, children: [for (final t in entry.tags.take(3)) TagChip(tag: t)]),
            ),
        ],
      );
    }
    final shadow = connectFrom
        ? [BoxShadow(color: p.accent, spreadRadius: 3), BoxShadow(color: p.accent.withValues(alpha: .25), spreadRadius: 6)]
        : selected
        ? [BoxShadow(color: p.accent, spreadRadius: 2)]
        : [BoxShadow(color: Colors.black.withValues(alpha: .07), blurRadius: 4, offset: const Offset(0, 1))];
    Widget view = Container(
      width: c.size.width,
      height: c.size.height,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: note ? noteBg : p.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border, width: groupColor != null ? 2 : 1),
        boxShadow: shadow,
      ),
      child: body,
    );
    if (entry != null && entry.done) {
      view = Opacity(
        opacity: .6,
        child: ColorFiltered(colorFilter: greyscale, child: view),
      );
    }
    return view;
  }
}

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.segments, this.selected, this.p);
  final List<(BoardLine, Offset, Offset)> segments;
  final String? selected;
  final Palette p;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (l, a, b) in segments) {
      final col = p.category(l.color);
      final w = l.id == selected ? 5.0 : 3.0;
      final paint = Paint()
        ..color = col
        ..strokeWidth = w
        ..strokeCap = l.style == LineStyle.dotted ? StrokeCap.round : StrokeCap.butt;
      final d = b - a;
      final len = d.distance;
      if (len < 1) continue;
      final dir = d / len;
      final end = l.arrow ? b - dir * 11 : b;
      switch (l.style) {
        case LineStyle.solid:
          canvas.drawLine(a, end, paint);
        case LineStyle.dashed:
          for (var t = 0.0; t < len - (l.arrow ? 11 : 0); t += 19) {
            canvas.drawLine(a + dir * t, a + dir * math.min(t + 12, len - (l.arrow ? 11 : 0)), paint);
          }
        case LineStyle.dotted:
          for (var t = 0.0; t < len - (l.arrow ? 11 : 0); t += w + 6) {
            canvas.drawCircle(a + dir * t, w / 2, Paint()..color = col);
          }
      }
      if (l.arrow) {
        final n = Offset(-dir.dy, dir.dx);
        final path = Path()
          ..moveTo(b.dx, b.dy)
          ..lineTo((b - dir * 14 + n * 7).dx, (b - dir * 14 + n * 7).dy)
          ..lineTo((b - dir * 14 - n * 7).dx, (b - dir * 14 - n * 7).dy)
          ..close();
        canvas.drawPath(path, Paint()..color = col);
      }
    }
  }

  @override
  bool shouldRepaint(_LinesPainter o) => true;
}

/// RepaintBoundary, von der sich ein beliebiger Ausschnitt als Bild festhalten lässt
/// (auch über den sichtbaren Bereich hinaus).
class _SnapBoundary extends SingleChildRenderObjectWidget {
  const _SnapBoundary({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSnapBoundary();
}

class _RenderSnapBoundary extends RenderRepaintBoundary {
  ui.Image? capture(Rect region, double pixelRatio) {
    final l = layer;
    if (l is! OffsetLayer) return null;
    try {
      return l.toImageSync(region, pixelRatio: pixelRatio);
    } catch (_) {
      return null;
    }
  }
}

/// Punkteraster im Hintergrund. Hört selbst auf Verschieben/Zoomen und malt alle Punkte
/// in einem einzigen Aufruf (vorher: ein Aufruf pro Punkt, weit herausgezoomt über 10.000).
class _DotsPainter extends CustomPainter {
  _DotsPainter(this.state, this.color) : super(repaint: state._tick);
  final _StoryboardPageState state;
  final Color color;

  // Ein Kästchen mit einem Punkt, das als Muster über die Fläche gelegt wird: ein einziger
  // Zeichenaufruf statt tausender Punkte (spart vor allem ohne Grafikkarte viel).
  static ui.Image? _tile;
  static (int, double, Color)? _tileKey;

  static ui.Image _tileFor(int step, double r, Color color) {
    final key = (step, r, color);
    if (_tile != null && _tileKey == key) return _tile!;
    final rec = PictureRecorder();
    final canvas = Canvas(rec);
    final paint = Paint()..color = color;
    // Punkt in alle vier Ecken, damit er beim Kacheln ganz erscheint.
    final e = step.toDouble();
    for (final o in [Offset.zero, Offset(e, 0), Offset(0, e), Offset(e, e)]) {
      canvas.drawCircle(o, r / 2, paint);
    }
    _tile?.dispose();
    _tile = rec.endRecording().toImageSync(step, step);
    _tileKey = key;
    return _tile!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = state.zoom, pan = state.pan;
    var step = boardGrid * zoom;
    while (step < 16) {
      step *= 2;
    }
    final r = math.max(1.6, 2.4 * zoom);
    final px = step.round();
    final tile = _tileFor(px, (r * 2).roundToDouble() / 2, color);
    // Kachel auf den genauen Rasterabstand strecken, damit die Punkte zum Einrasten passen.
    final k = step / px;
    final m = Matrix4.identity()
      ..translateByDouble(pan.dx % step, pan.dy % step, 0, 1)
      ..scaleByDouble(k, k, 1, 1);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = ui.ImageShader(tile, TileMode.repeated, TileMode.repeated, m.storage),
    );
  }

  @override
  bool shouldRepaint(_DotsPainter o) => o.color != color || o.state != state;
}

// ---- Seitenleiste rechts ----
class _PanelFrame extends StatelessWidget {
  const _PanelFrame({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(height: 12), w],
      ],
    ),
  );
}

/// Speichern-Knopf: zeigt, ob es ungespeicherte Änderungen gibt. Beim Verlassen wird ohnehin gespeichert.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.dirty, required this.compact, required this.onSave});
  final bool dirty, compact;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final tip = dirty
        ? 'Speichern und abgleichen (Strg+S). Beim Verlassen des Storyboards wird automatisch gespeichert.'
        : 'Alles gespeichert';
    if (compact) {
      return dirty
          ? IconButton.filled(tooltip: tip, onPressed: onSave, icon: const Icon(Icons.save_outlined))
          : IconButton.outlined(tooltip: tip, onPressed: null, icon: const Icon(Icons.check));
    }
    return Tooltip(
      message: tip,
      child: dirty
          ? FilledButton.icon(onPressed: onSave, icon: const Icon(Icons.save_outlined, size: 18), label: const Text('Speichern'))
          : OutlinedButton.icon(onPressed: null, icon: const Icon(Icons.check, size: 18), label: const Text('Gespeichert')),
    );
  }
}

class _CardPanel extends StatefulWidget {
  const _CardPanel({
    super.key,
    required this.board,
    required this.card,
    required this.onBoard,
    required this.onRemove,
    required this.onChanged,
  });
  final Board board;
  final BoardCard card;
  final ValueChanged<String?> onBoard;
  final VoidCallback onRemove, onChanged;

  @override
  State<_CardPanel> createState() => _CardPanelState();
}

class _CardPanelState extends State<_CardPanel> {
  late final text = TextEditingController(text: widget.card.text);
  late AppStore store;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final c = widget.card;
    if (c.kind == CardKind.note) {
      return _PanelFrame(
        children: [
          Text(
            'Notizkarte',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
          ),
          TextField(
            controller: text,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Text'),
            onChanged: (v) {
              c.text = v;
              store.touchBoard(widget.board);
              widget.onChanged();
            },
          ),
          FilledButton.icon(
            onPressed: () async {
              final e = await store.convertNoteToIdea(widget.board, c);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('„${e.title}“ ist jetzt eine Idee in „${store.category(e.categoryId)?.name ?? 'Worldbuilding'}“.'),
                  ),
                );
              }
              widget.onChanged();
            },
            icon: const Icon(Icons.lightbulb_outline),
            label: const Text('In Idee umwandeln'),
          ),
          Text(
            'Erste Zeile wird zum Titel, der Rest zum Text. Die Karte bleibt an ihrer Stelle.',
            style: TextStyle(fontSize: 12, color: p.muted),
          ),
          OutlinedButton(onPressed: widget.onRemove, child: const Text('Vom Board nehmen')),
        ],
      );
    }
    final e = c.entryId == null ? null : store.entry(c.entryId!);
    if (e == null || e.deleted) {
      return _PanelFrame(
        children: [
          Text('Diese Idee wurde gelöscht.', style: TextStyle(fontSize: 15, color: p.muted)),
          OutlinedButton(onPressed: widget.onRemove, child: const Text('Karte entfernen')),
        ],
      );
    }
    final cat = store.category(e.categoryId);
    final boards = store.boardsOfEntry(e.id);
    return _PanelFrame(
      children: [
        if (cat != null)
          Align(
            alignment: Alignment.centerLeft,
            child: CategoryChip(name: cat.name, color: p.category(cat.color)),
          ),
        Text(
          e.title.isEmpty ? 'Ohne Titel' : e.title,
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: p.ink),
        ),
        if (e.text.trim().isNotEmpty)
          Text(
            e.text,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, height: 1.5, color: p.muted),
          ),
        if (e.tags.isNotEmpty) Wrap(spacing: 4, runSpacing: 4, children: [for (final t in e.tags) TagChip(tag: t)]),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: p.ground, borderRadius: BorderRadius.circular(10)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Liegt auf',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final b in boards)
                    ChoiceChip(label: Text(b.name), selected: b.id == widget.board.id, onSelected: (_) => widget.onBoard(b.id)),
                ],
              ),
            ],
          ),
        ),
        FilledButton.icon(onPressed: () => openEntry(context, e), icon: const Icon(Icons.open_in_new), label: const Text('Idee öffnen')),
        OutlinedButton(onPressed: widget.onRemove, child: const Text('Vom Board nehmen')),
      ],
    );
  }
}

class _LinePanel extends StatefulWidget {
  const _LinePanel({super.key, required this.board, required this.line, required this.onRemove, required this.onChanged});
  final Board board;
  final BoardLine line;
  final VoidCallback onRemove, onChanged;

  @override
  State<_LinePanel> createState() => _LinePanelState();
}

class _LinePanelState extends State<_LinePanel> {
  late final label = TextEditingController(text: widget.line.label);
  late AppStore store;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
  }

  @override
  void dispose() {
    label.dispose();
    super.dispose();
  }

  void _set(VoidCallback f) {
    setState(f);
    store.touchBoard(widget.board);
    widget.onChanged();
  }

  String _name(String cardId) {
    final c = widget.board.card(cardId);
    if (c == null) return '';
    if (c.kind == CardKind.note) return c.text.split('\n').first;
    final e = c.entryId == null ? null : store.entry(c.entryId!);
    return e == null || e.title.isEmpty ? 'Ohne Titel' : e.title;
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l = widget.line;
    return _PanelFrame(
      children: [
        Text(
          'Linie',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
        ),
        Text('Von „${_name(l.from)}“ zu „${_name(l.to)}“', style: TextStyle(fontSize: 13, color: p.muted)),
        TextField(
          controller: label,
          decoration: const InputDecoration(labelText: 'Beschriftung', hintText: 'z. B. verrät'),
          onChanged: (v) {
            l.label = v;
            store.touchBoard(widget.board);
            widget.onChanged();
          },
        ),
        SegmentedButton<LineStyle>(
          showSelectedIcon: false,
          style: const ButtonStyle(
            padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
            visualDensity: VisualDensity.compact,
          ),
          segments: [
            for (final s in LineStyle.values)
              ButtonSegment(
                value: s,
                label: Text(s.label, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 12)),
              ),
          ],
          selected: {l.style},
          onSelectionChanged: (v) => _set(() => l.style = v.first),
        ),
        _Swatches(selected: l.color, onPick: (c) => _set(() => l.color = c), size: 34),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mit Pfeil (Richtung)'),
          value: l.arrow,
          onChanged: (v) => _set(() => l.arrow = v),
        ),
        OutlinedButton(
          onPressed: widget.onRemove,
          style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Linie löschen'),
        ),
      ],
    );
  }
}

class _GroupPanel extends StatefulWidget {
  const _GroupPanel({super.key, required this.board, required this.group, required this.onRemove, required this.onChanged});
  final Board board;
  final BoardGroup group;
  final VoidCallback onRemove, onChanged;

  @override
  State<_GroupPanel> createState() => _GroupPanelState();
}

class _GroupPanelState extends State<_GroupPanel> {
  late final title = TextEditingController(text: widget.group.title);
  late AppStore store;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
  }

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  void _set(VoidCallback f) {
    setState(f);
    store.touchBoard(widget.board);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final g = widget.group;
    final n = widget.board.membersOf(g).length;
    return _PanelFrame(
      children: [
        Text(
          'Abschnitt',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
        ),
        TextField(
          controller: title,
          decoration: const InputDecoration(labelText: 'Titel'),
          onChanged: (v) {
            g.title = v;
            store.touchBoard(widget.board);
            widget.onChanged();
          },
        ),
        Text('Farbe der Umrandung', style: TextStyle(fontSize: 13, color: p.muted)),
        _Swatches(selected: g.color, onPick: (c) => _set(() => g.color = c), size: 34),
        Text(
          '${n == 1 ? '1 Karte liegt' : '$n Karten liegen'} darin. Ziehst du den Rahmen, wandern sie mit; der Griff unten rechts ändert die Größe.',
          style: TextStyle(fontSize: 13, color: p.muted),
        ),
        OutlinedButton.icon(
          onPressed: () => _set(() => g.collapsed = !g.collapsed),
          icon: Icon(g.collapsed ? Icons.unfold_more : Icons.unfold_less),
          label: Text(g.collapsed ? 'Aufklappen' : 'Einklappen'),
        ),
        OutlinedButton(
          onPressed: widget.onRemove,
          style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: const Text('Umrandung entfernen (Karten bleiben)'),
        ),
      ],
    );
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches({required this.selected, required this.onPick, required this.size});
  final int selected;
  final ValueChanged<int> onPick;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final c in categoryColors)
          Semantics(
            label: 'Farbe',
            selected: c == selected,
            button: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onPick(c),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: p.category(c),
                  shape: BoxShape.circle,
                  border: Border.all(color: c == selected ? p.ink : p.card, width: 3),
                  boxShadow: [BoxShadow(color: p.line, spreadRadius: 1)],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ---- Idee aufs Board legen ----
class _IdeaPicker extends StatefulWidget {
  const _IdeaPicker({required this.exclude});
  final Set<String> exclude;

  @override
  State<_IdeaPicker> createState() => _IdeaPickerState();
}

class _IdeaPickerState extends State<_IdeaPicker> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final list = store.entries
        .where((e) => !widget.exclude.contains(e.id))
        .where((e) => q.isEmpty || '${e.title} ${e.text} ${e.tags.join(' ')}'.toLowerCase().contains(q.toLowerCase()))
        .toList();
    return AlertDialog(
      title: const Text('Idee aufs Board legen'),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Ideen durchsuchen …'),
              onChanged: (v) => setState(() => q = v.trim()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text('Keine passende Idee, die noch nicht auf dem Board liegt.', style: TextStyle(color: p.muted)),
                    )
                  : ListView(
                      children: [
                        for (final e in list)
                          ListTile(
                            leading: Icon(Icons.circle, size: 12, color: p.category(store.category(e.categoryId)?.color ?? 0xFF4F46E5)),
                            title: Text(e.title.isEmpty ? 'Ohne Titel' : e.title),
                            subtitle: e.tags.isEmpty ? null : Text(e.tags.map((t) => '#$t').join(' ')),
                            onTap: () => Navigator.pop(context, e),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen'))],
    );
  }
}

// ---- Zeitleiste ----
class _TimelineView extends StatelessWidget {
  const _TimelineView({required this.board, required this.selected, required this.onPick});
  final Board board;
  final Set<String> selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final b = board;
    List<String> tagsOf(BoardCard c) =>
        c.kind == CardKind.idea && c.entryId != null ? (store.entry(c.entryId!)?.tags ?? const []) : const [];
    final t = buildTimeline(b, tagsOf);
    final allTags = {for (final c in b.cards) ...tagsOf(c)}.toList()..sort();
    const headW = 130.0, colW = 210.0;
    Color strandColor(String? tag) => tag == null ? p.muted : (tagColorOf(context, tag) ?? p.ink);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Handlungsstränge (Tags):', style: TextStyle(fontSize: 13, color: p.muted)),
            if (allTags.isEmpty) Text('Noch keine Tags auf diesem Board.', style: TextStyle(fontSize: 13, color: p.muted)),
            for (final tag in allTags)
              FilterChip(
                avatar: TagColorDot(tag: tag, size: 12),
                label: Text('#$tag'),
                selected: b.strands.contains(tag),
                onSelected: (on) {
                  if (on) {
                    b.strands = [...b.strands, tag];
                  } else {
                    b.strands = b.strands.where((x) => x != tag).toList();
                  }
                  store.touchBoard(b, notify: true);
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (b.cards.isEmpty)
          Text(
            'Noch keine Karten auf diesem Board. Leg im Board Ideen in die Abschnitte, dann erscheinen sie hier.',
            style: TextStyle(fontSize: 14, color: p.muted),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(width: headW),
                    for (final g in t.columns)
                      SizedBox(
                        width: colW + 8,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            decoration: BoxDecoration(
                              color: g == null ? p.muted : p.category(g.color),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              g?.title ?? 'Ohne Abschnitt',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.dark ? Colors.black : Colors.white),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                for (final (ri, tag) in t.rows.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: headW,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10, right: 8),
                            child: Text(
                              tag == null ? 'Weitere' : '#$tag',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: strandColor(tag)),
                            ),
                          ),
                        ),
                        for (final (ci, g) in t.columns.indexed)
                          Container(
                            width: colW,
                            margin: const EdgeInsets.only(right: 8),
                            constraints: const BoxConstraints(minHeight: 72),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: strandColor(tag).withValues(alpha: .07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final c in t.cells[ri][ci])
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: _TimelineCard(
                                      card: c,
                                      border: g == null ? p.line : p.category(g.color),
                                      selected: selected.contains(c.id),
                                      onTap: () => onPick(c.id),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          'Spalten = Abschnitte des Boards von links nach rechts. Zeilen = Tags, die du oben als Handlungsstrang markierst. '
          'Eine Karte zählt zum ersten passenden Strang.',
          style: TextStyle(fontSize: 12, color: p.muted),
        ),
      ],
    );
  }
}

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.card, required this.border, required this.selected, required this.onTap});
  final BoardCard card;
  final Color border;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final note = card.kind == CardKind.note;
    final e = card.entryId == null ? null : store.entry(card.entryId!);
    final cat = e == null ? null : store.category(e.categoryId);
    final title = note
        ? card.text.trim().replaceAll('\n', ' ')
        : (e == null || e.deleted ? 'Idee wurde gelöscht' : (e.title.isEmpty ? 'Ohne Titel' : e.title));
    final done = e?.done ?? false;
    final tile = Material(
      color: note ? (p.dark ? const Color(0xFF3A3218) : const Color(0xFFFEF3C7)) : p.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? p.accent : border, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        onDoubleTap: e == null ? null : () => openEntry(context, e),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                note ? 'Notiz' : (cat?.name ?? 'Idee'),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: cat == null ? p.muted : p.category(cat.color)),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: done ? p.muted : p.ink,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return done ? Opacity(opacity: .7, child: tile) : tile;
  }
}
