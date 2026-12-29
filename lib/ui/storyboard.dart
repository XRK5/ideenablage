import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, ImageShader;
import 'dart:ui' show PictureRecorder, TileMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../linux_desktop.dart';
import '../main.dart';
import '../models.dart';
import '../search.dart';
import '../store.dart';
import '../storyboard_model.dart';
import 'board.dart';
import 'data_actions.dart' show exportBoardFlow, importBoardFlow;
import 'file_drop.dart';
import 'menus.dart';
import 'nav.dart';
import 'pan_zoom.dart';
import 'prompt_panel.dart';
import 'shell.dart' show Section;
import 'entry_page.dart';
import 'theme.dart';
import 'view_memory.dart';
import 'worlds_ui.dart';
import 'lexicon.dart' show steckbriefFacts;
import 'steckbrief.dart';
import '../worldbuilding.dart';
import '../i18n.dart';

/// Wunsch, ein bestimmtes Board zu zeigen (z. B. aus dem Rückverweis in einer Idee). Die Shell hört darauf.
final storyboardRequest = ValueNotifier<String?>(null);

enum _View { board, timeline }

enum _DragKind { pan, card, group, resize, line, cardResize, select }

/// Kopierte Karten (über Boards hinweg): Karten als JSON und die Linien zwischen ihnen.
({List<Map<String, dynamic>> cards, List<Map<String, dynamic>> lines})? _clipboard;

class _Drag {
  _Drag(this.kind, this.id, this.downLocal);
  _DragKind kind;

  /// Handy: Karte erst nach kurzem Halten verschieben (vorher schiebt der Finger die Ansicht).
  bool waitHold = false;
  Size size = Size.zero;

  /// Größe vor dem Ziehen am Griff (null = Standardgröße).
  double? oldW, oldH;
  final String? id;
  final Offset downLocal;

  /// Bildschirmposition (für Menüs).
  Offset downGlobal = Offset.zero;

  /// Handy: Karte wurde durch Halten gepackt (Loslassen ohne Ziehen öffnet das Menü).
  bool held = false;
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
  const StoryboardPage({super.key, required this.boardId, required this.onBoard, this.onSection, this.fullscreen = false, this.onFullscreen});
  final String? boardId;

  /// Handy-Vollbild: Kopfzeile und App-Leiste unten ausgeblendet.
  final bool fullscreen;
  final ValueChanged<bool>? onFullscreen;
  final ValueChanged<String?> onBoard;

  /// Öffnet Beziehungsnetz, Welt-Zeitleiste oder Landkarten (Zurück führt wieder hierher).
  final ValueChanged<Section>? onSection;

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

  /// Auswahlrahmen beim Ziehen (Board-Koordinaten).
  Rect? selRect;
  Size canvasSize = const Size(900, 600);
  final Map<int, Offset> pointers = {};
  double? pinchDist, pinchZoom;
  Offset? pinchMid, pinchPan;
  String? shownId;
  String? lastTapId;
  DateTime lastTap = DateTime(2000);
  final focus = FocusNode();
  String? _shownBoard;

  /// Neu angelegte Idee: Titelfeld im Bearbeiten gleich zum Tippen bereit.
  String? focusTitleOf;

  /// Doppelklick auf eine freie Stelle (Position in Board-Koordinaten).
  Offset? lastBgTap;
  DateTime lastBgTime = DateTime(2000);

  /// Handy: Bearbeitungsfeld nur auf Wunsch (Doppeltipp auf Notiz, Stift-Knopf, Linie oder Abschnitt antippen).
  bool panelOpen = false;

  /// Bearbeitungsfeld zeigt den Prompt aus dem Board („Als Prompt …“).
  bool promptOpen = false;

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

  /// Schalter „Speichern“: null = noch unentschieden (schaltet sich bei der ersten Änderung ein),
  /// false = Änderungen beim Verlassen verwerfen. Gilt für das gerade gezeigte Board, pro Öffnen.
  bool? _saveMode;

  void _setSaveMode(Board b, bool on) {
    _saveMode = on;
    _store?.holdBoard(b.id, !on);
    setState(() {});
  }

  /// Board verlassen: speichern oder (Schalter aus) verwerfen.
  Future<void> _leaveBoard(AppStore store, String id) async {
    final discard = _saveMode == false;
    _saveMode = null;
    if (discard) {
      await store.discardBoard(id);
    } else {
      await store.commitBoards();
    }
  }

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
      final view = Offset.zero & ro.size;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final (region, ratio) = snapRegion(view, dpr, _store?.boardQuality ?? BoardQuality.sharp);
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
    // Scharf: schon bei kleinerem Zoom neu festhalten, damit das Bild nicht hochgerechnet wirkt.
    final sharp = _store?.boardQuality == BoardQuality.sharp;
    final hi = sharp ? 1.2 : 1.6, lo = sharp ? .8 : .6;
    if (!_snapRect.contains(view.topLeft) || !_snapRect.contains(view.bottomRight) || ratio > hi || ratio < lo) {
      _dropSnap();
      _scheduleCapture();
    }
  }

  @override
  void initState() {
    super.initState();
    pageBack = _onBack;
  }

  void _showAsBoard() => setState(() {
        view = _View.board;
        ViewMemory.of(_store!).boardAsTimeline = false;
      });

  /// Ausschnitt und Zoom des gezeigten Boards merken (gilt, solange die App läuft).
  void _rememberView() {
    if (shownId != null && _store != null) ViewMemory.of(_store!).canvas[shownId!] = (pan: pan, zoom: zoom);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_store == null) {
      _store = AppScope.of(context);
      if (ViewMemory.of(_store!).boardAsTimeline) view = _View.timeline;
      // Solange das Storyboard offen ist, wird nicht automatisch abgeglichen. Vorher aber den neuesten
      // Stand holen; ungespeicherte Änderungen werden dabei zusammengeführt, nicht überschrieben.
      _store!.sync.pullIfStale(minGap: const Duration(seconds: 30));
      _store!.sync.editorOpened();
    }
  }

  @override
  void dispose() {
    if (pageBack == _onBack) pageBack = null;
    _rememberView();
    // Storyboard verlassen: Änderungen speichern (oder mit Schalter aus verwerfen), danach wird abgeglichen.
    final store = _store;
    final shown = _shownBoard;
    if (store != null) {
      (shown != null ? _leaveBoard(store, shown) : store.commitBoards()).whenComplete(store.sync.editorClosed);
    }
    focus.dispose();
    _wheelEnd?.cancel();
    _tickTimer?.cancel();
    _hintTimer?.cancel();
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
    if (widget.fullscreen) {
      _setFullscreen(false);
      return true;
    }
    return false;
  }

  /// Merkt eine Änderung vor (gespeichert wird beim Verlassen oder mit „Speichern“).
  void _touch(Board b) {
    final store = AppScope.of(context);
    final wasDirty = store.isBoardDirty(b.id);
    store.touchBoard(b);
    _record(b);
    // Erste Änderung: Schalter „Speichern“ geht an (außer er wurde vorher ausgeschaltet).
    final arm = _saveMode == null;
    _saveMode ??= true;
    if ((!wasDirty || arm) && mounted) setState(() {});
  }

  // ---- Rückgängig / Wiederholen ----
  // Nach jeder Änderung wird der Stand des Boards gemerkt. Schnell aufeinanderfolgende Änderungen
  // (Tippen im Bearbeitungsfeld) zählen als ein Schritt.
  final List<String> _undo = [], _redo = [];
  Board? _histOf;
  String _histLast = '';
  DateTime _histAt = DateTime(2000);
  static const _histMax = 100;

  static String _stateOf(Board b) => jsonEncode({...b.toJson()}..remove('updatedAt'));

  /// Anderes Board (oder vom Abgleich ersetzt): Verlauf neu beginnen.
  int _histRev = 0;

  void _histFor(Board b) {
    if (identical(_histOf, b) && _histRev == b.revision) return;
    _histOf = b;
    _histRev = b.revision;
    _undo.clear();
    _redo.clear();
    _histLast = _stateOf(b);
  }

  void _record(Board b) {
    _histFor(b);
    final now = _stateOf(b);
    if (now == _histLast) return;
    final t = DateTime.now();
    final merge = _undo.isNotEmpty && t.difference(_histAt) < const Duration(milliseconds: 800) && _typing;
    if (!merge) {
      _undo.add(_histLast);
      if (_undo.length > _histMax) _undo.removeAt(0);
    }
    _histAt = t;
    _histLast = now;
    final hadRedo = _redo.isNotEmpty;
    _redo.clear();
    // Knöpfe Rückgängig/Wiederholen werden aktiv bzw. inaktiv.
    if ((_undo.length == 1 && !merge) || hadRedo) {
      if (mounted) setState(() {});
    }
  }

  /// Änderung kommt aus einem Textfeld (wird zu einem Schritt zusammengefasst).
  bool _typing = false;

  void _changedInPanel(Board b) {
    _typing = FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    _record(b);
    _typing = false;
    setState(() {});
  }

  void _restore(Board b, String state) {
    final n = Board.fromJson({...jsonDecode(state) as Map<String, dynamic>, 'id': b.id});
    b
      ..name = n.name
      ..strands = n.strands
      ..hiddenTracks = n.hiddenTracks
      ..cards = n.cards
      ..groups = n.groups
      ..lines = n.lines;
    _histLast = state;
    _cardCache.clear();
    final store = AppScope.of(context);
    setState(() {
      _clearSelection();
      from = null;
      panelOpen = false;
    });
    store.touchBoard(b, notify: true);
  }

  void _undoStep(Board b) {
    _histFor(b);
    if (_undo.isEmpty) return;
    _redo.add(_histLast);
    _restore(b, _undo.removeLast());
  }

  void _redoStep(Board b) {
    _histFor(b);
    if (_redo.isEmpty) return;
    _undo.add(_histLast);
    _restore(b, _redo.removeLast());
  }

  Future<void> _save() async {
    final store = AppScope.of(context);
    final b = _board(store);
    if (b != null && _saveMode != true) {
      _saveMode = true;
      store.holdBoard(b.id, false);
    }
    await store.commitBoards();
    store.sync.flush();
    if (mounted) setState(() {});
  }

  /// Anderes Board zeigen: vorher das aktuelle speichern (oder mit Schalter aus verwerfen).
  Future<void> _switchBoard(String? id) async {
    final store = AppScope.of(context);
    final shown = _shownBoard;
    if (shown != null) await _leaveBoard(store, shown);
    if (!mounted) return;
    widget.onBoard(id);
  }

  /// Nach einem Sprung: diese Karte zeigen und auswählen.
  String? pendingFocus;

  /// Springt in ein anderes Board (Abzweig, Einstieg, Rückkehr) und zeigt dort die Zielkarte.
  Future<void> _jumpTo(String boardId, String? cardId) async {
    final store = AppScope.of(context);
    if (store.board(boardId) == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Dieses Board gibt es nicht mehr.'))));
      return;
    }
    pendingFocus = cardId;
    if (boardId == _shownBoard) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusPending());
      return;
    }
    await _switchBoard(boardId);
  }

  void _focusPending() {
    final id = pendingFocus;
    pendingFocus = null;
    if (id == null || !mounted) return;
    final b = _board(AppScope.of(context));
    final c = b?.card(id);
    if (b == null || c == null) return;
    setState(() {
      _clearSelection();
      sel.add(c.id);
      if (zoom < .6) zoom = .8;
      pan = Offset(canvasSize.width / 2, canvasSize.height / 2) - b.visibleRect(c).center * zoom;
    });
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
  ({_DragKind kind, String? id, bool fold}) _hit(Board b, Offset pos, {bool touch = false}) {
    // Griff zum Vergrößern der ausgewählten Karte (am Handy größer).
    if (sel.length == 1) {
      final c = b.card(sel.first);
      if (c != null && !b.isHidden(c) && _cardHandle(c, touch).contains(pos)) {
        return (kind: _DragKind.cardResize, id: c.id, fold: false);
      }
    }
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
      final hs = (touch ? 44 : 28) / math.max(zoom, .5);
      final handle = Rect.fromLTWH(g.x + g.w - hs, g.y + g.h - hs, hs, hs);
      if (handle.contains(pos)) return (kind: _DragKind.resize, id: g.id, fold: false);
      final tag = Rect.fromLTWH(g.x + 12, g.y - 18, math.min(g.w - 24, 40 + g.title.length * 8.0), 34);
      final band = 16 / zoom;
      final onBorder = g.rect.inflate(band / 2).contains(pos) && !g.rect.deflate(band).contains(pos);
      if (tag.contains(pos) || onBorder) return (kind: _DragKind.group, id: g.id, fold: false);
      // Verbinden: auch die freie Fläche im Abschnitt wählt den Abschnitt (Pfeil von Abschnitt zu Abschnitt).
      if (connect && g.rect.contains(pos)) return (kind: _DragKind.group, id: g.id, fold: false);
    }
    return (kind: _DragKind.pan, id: null, fold: false);
  }

  /// Griff unten rechts an der ausgewählten Karte (Bildschirmgröße bleibt gleich, egal wie weit gezoomt).
  Rect _cardHandle(BoardCard c, bool touch) {
    final r = (touch ? 22.0 : 12.0) / zoom;
    return Rect.fromCircle(center: c.rect.bottomRight, radius: r);
  }

  Rect _foldRect(BoardGroup g) => g.collapsed ? Rect.fromLTWH(g.x + 16, g.y + 15, 26, 26) : Rect.fromLTWH(g.x + 22, g.y - 13, 26, 26);

  (Offset, Offset)? _segment(Board b, BoardLine l) {
    final a = b.card(l.from), c = b.card(l.to);
    if (a != null && c != null) {
      final ga = b.groupAt(a), gc = b.groupAt(c);
      if (ga != null && ga.collapsed && ga.id == gc?.id) return null;
    }
    final ra = b.endpointRect(l.from), rc = b.endpointRect(l.to);
    if (ra == null || rc == null) return null;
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
    if (pointers.length == 1 && e.kind == PointerDeviceKind.mouse && e.buttons == kSecondaryMouseButton) {
      _secondary(b, e.localPosition, e.position);
      return;
    }
    if (pointers.length > 2 || (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton)) return;
    final pos = _toCanvas(e.localPosition);
    final touch = e.kind == PointerDeviceKind.touch;
    var h = _hit(b, pos, touch: touch);
    // Umschalt (am Handy: Mehrfachauswahl) + Ziehen auf freier Fläche: Auswahlrahmen.
    if (h.kind == _DragKind.pan && !connect && (HardwareKeyboard.instance.isShiftPressed || multi)) {
      h = (kind: _DragKind.select, id: null, fold: false);
    }
    if (h.fold) {
      final g = b.group(h.id!)!;
      setState(() => g.collapsed = !g.collapsed);
      _touch(b);
      return;
    }
    final d = _Drag(h.kind, h.id, e.localPosition)
      ..downGlobal = e.position
      ..panStart = pan
      ..cards = {for (final c in b.cards) c.id: Offset(c.x, c.y)}
      ..groups = {for (final g in b.groups) g.id: g.rect};
    if (h.kind == _DragKind.card) d.home = b.groupAt(b.card(h.id!)!)?.id;
    if (h.kind == _DragKind.cardResize) {
      final c = b.card(h.id!)!;
      d
        ..size = c.size
        ..oldW = c.w
        ..oldH = c.h;
    }
    if (h.kind == _DragKind.group) d.members = b.membersOf(b.group(h.id!)!).map((c) => c.id).toList();
    drag = d;
    // Handy: Eine nicht ausgewählte Karte wandert erst nach kurzem Halten mit dem Finger.
    // Wer gleich wischt, schiebt die Ansicht – so lässt sich auch auf vollen Boards blättern.
    if (touch && h.kind == _DragKind.card && !sel.contains(h.id) && !connect) {
      d.waitHold = true;
      Timer(const Duration(milliseconds: 300), () {
        if (drag != d || !d.waitHold || !mounted) return;
        d.waitHold = false;
        d.held = true;
        HapticFeedback.mediumImpact();
        setState(() {
          _clearSelection();
          sel.add(d.id!);
          panelOpen = false;
        });
      });
    }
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
    if (d.waitHold) {
      if (screen.distance < 8) return;
      // Gewischt, bevor die Karte „gepackt“ war: Ansicht schieben.
      d.waitHold = false;
      d.kind = _DragKind.pan;
    }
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
          // Was man zieht, liegt oben (Reihenfolge der Karten = Stapelung).
          final top = b.cards.where((c) => ids.contains(c.id)).toList();
          b.cards
            ..removeWhere((c) => ids.contains(c.id))
            ..addAll(top);
          _beginFast(cards: ids, groups: {?d.home});
        case _DragKind.group || _DragKind.resize:
          final g = b.group(d.id!)!;
          _beginFast(cards: {for (final c in b.membersOf(g)) c.id}, groups: {g.id});
        case _DragKind.cardResize:
          _beginFast(cards: {d.id!});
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
        case _DragKind.cardResize:
          final c = b.card(d.id!)!;
          c.w = (d.size.width + delta.dx).clamp(BoardCard.minSize.width, BoardCard.maxSize.width);
          c.h = (d.size.height + delta.dy).clamp(BoardCard.minSize.height, BoardCard.maxSize.height);
        case _DragKind.select:
          selRect = Rect.fromPoints(_toCanvas(d.downLocal), _toCanvas(e.localPosition));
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
    if (selRect != null) {
      final r = selRect!;
      selRect = null;
      if (!cancel) {
        setState(() {
          if (!HardwareKeyboard.instance.isShiftPressed && !multi) _clearSelection();
          selLine = null;
          selGroup = null;
          for (final c in b.cards) {
            if (!b.isHidden(c) && c.rect.overlaps(r)) sel.add(c.id);
          }
        });
      } else {
        _redraw();
      }
      return;
    }
    if (cancel) {
      // Zweiter Finger beim Ziehen: Gezogenes springt zurück, statt halb verschoben liegenzubleiben.
      if (d.moved) _putBack(b, d);
      return;
    }
    if (d.kind == _DragKind.select) return;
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
          case _DragKind.cardResize:
            final c = b.card(d.id!)!;
            c.w = math.max(BoardCard.minSize.width, snapToGrid(c.w!));
            c.h = math.max(BoardCard.minSize.height, snapToGrid(c.h!));
            // Zurück auf (fast) Standardgröße: wieder als Standard speichern.
            if ((c.w! - c.defaultSize.width).abs() < 1 && (c.h! - c.defaultSize.height).abs() < 1) {
              c.w = null;
              c.h = null;
            }
          case _DragKind.pan || _DragKind.line || _DragKind.select:
            break;
        }
      });
      if (d.kind != _DragKind.pan) _touch(b);
      return;
    }
    _tap(d, b, store);
  }

  void _putBack(Board b, _Drag d) {
    final order = {for (final (i, id) in d.cards.keys.indexed) id: i};
    setState(() {
      for (final c in b.cards) {
        final at = d.cards[c.id];
        if (at == null) continue;
        c
          ..x = at.dx
          ..y = at.dy;
        if (d.kind == _DragKind.cardResize && c.id == d.id) {
          c
            ..w = d.oldW
            ..h = d.oldH;
        }
      }
      b.cards.sort((x, y) => (order[x.id] ?? 0).compareTo(order[y.id] ?? 0));
      for (final g in b.groups) {
        final r = d.groups[g.id];
        if (r == null) continue;
        g
          ..x = r.left
          ..y = r.top
          ..w = r.width
          ..h = r.height;
      }
    });
  }

  void _tap(_Drag d, Board b, AppStore store) {
    final now = DateTime.now();
    final double = d.id != null && d.id == lastTapId && now.difference(lastTap) < const Duration(milliseconds: 350);
    lastTapId = d.id;
    lastTap = now;
    setState(() {
      switch (d.kind) {
        case _DragKind.pan:
          final pos = _toCanvas(d.downLocal);
          final bgDouble = lastBgTap != null &&
              (pos - lastBgTap!).distance < 24 / zoom &&
              now.difference(lastBgTime) < const Duration(milliseconds: 400);
          lastBgTap = bgDouble ? null : pos;
          lastBgTime = now;
          _clearSelection();
          from = null;
          panelOpen = false;
          if (bgDouble && !connect) WidgetsBinding.instance.addPostFrameCallback((_) => _createIdeaAt(b, pos));
        case _DragKind.card:
          if (connect) {
            _connectTo(b, store, d.id!);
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
          panelOpen = false;
          if (c == null || shift) break;
          if (d.held) {
            // Handy: gehalten und ohne Ziehen losgelassen: Menü der Karte.
            WidgetsBinding.instance.addPostFrameCallback((_) => _cardMenu(b, c, d.downGlobal));
          } else if (!c.isJump) {
            // Antippen bzw. Klick: Vorschau in der Mitte (Text scrollbar). Bearbeiten über Rechtsklick/Halten.
            WidgetsBinding.instance.addPostFrameCallback((_) => _preview(b, c));
          } else if (double && c.targetBoardId != null) {
            // Sprungkarte: Doppelklick springt.
            WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(c.targetBoardId!, c.targetCardId));
          }
        case _DragKind.group when connect:
          _connectTo(b, store, d.id!);
        case _DragKind.group || _DragKind.resize:
          _clearSelection();
          selGroup = d.id;
          panelOpen = true;
        case _DragKind.cardResize || _DragKind.select:
          break;
        case _DragKind.line:
          _clearSelection();
          selLine = d.id;
          panelOpen = true;
      }
    });
  }

  /// Verbinden: erstes Antippen merkt den Anfang (Karte oder Abschnitt), zweites zieht die Linie.
  /// Die Linie bekommt die Farbe des Anfangs.
  void _connectTo(Board b, AppStore store, String id) {
    if (from == null || from == id || b.endpointRect(from!) == null) {
      from = from == id ? null : id;
      return;
    }
    final l = BoardLine(id: store.newId(), from: from!, to: id, color: _colorOf(b, store, from!));
    b.lines.add(l);
    from = null;
    _clearSelection();
    selLine = l.id;
    _touch(b);
  }

  /// Farbe eines Objekts: Abschnitt = seine Farbe; Karte = Farbe ihres Abschnitts, sonst die Kategorie
  /// der Idee; Sprungkarten grün; sonst die gewählte Farbe.
  int _colorOf(Board b, AppStore store, String id) {
    final g = b.group(id);
    if (g != null) return g.color;
    final c = b.card(id);
    if (c == null) return color;
    if (c.isJump) return _jumpColor;
    final home = b.groupAt(c);
    if (home != null) return home.color;
    final e = c.entryId == null ? null : store.entry(c.entryId!);
    final cat = e == null ? null : store.category(e.categoryId);
    return cat?.color ?? color;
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

  // ---- Touchpad-Gesten (zwei Finger) ----
  double _padZoom0 = 1;
  Offset _padAnchor = Offset.zero;

  void _padStart(PointerPanZoomStartEvent e) {
    _padZoom0 = zoom;
    _padAnchor = _toCanvas(e.localPosition);
    if (!_fast) _beginFast();
    _wheelEnd?.cancel();
  }

  void _padUpdate(PointerPanZoomUpdateEvent e) {
    // Zoomen um die Stelle unter dem Mauszeiger, dabei mitschieben (ohne Zoom: nur schieben).
    zoom = (_padZoom0 * e.scale).clamp(0.25, 2.5).toDouble();
    pan = e.localPosition + e.pan - _padAnchor * zoom;
    _checkSnap();
    _redraw();
  }

  void _padEnd(PointerPanZoomEndEvent e) {
    if (drag == null && pointers.length < 2) _endFast();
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
    final picked = await showDialog<List<Entry>>(
      context: context,
      builder: (_) => _IdeaPicker(exclude: onBoard),
    );
    if (picked == null || !mounted) return;
    if (picked.isEmpty) {
      await _createIdeaAt(b, (_freeSpot(b, BoardCard.ideaSize) & BoardCard.ideaSize).center);
      return;
    }
    // Mehrere liegen als Block nebeneinander auf einer freien Stelle, in der Reihenfolge der Liste.
    const size = BoardCard.ideaSize, gap = boardGrid * 2;
    final cols = math.min(picked.length, math.max(3, math.sqrt(picked.length * 1.4).ceil()));
    final rows = (picked.length / cols).ceil();
    final block = Size(cols * (size.width + gap) - gap, rows * (size.height + gap) - gap);
    final at = _freeSpot(b, block);
    setState(() {
      _clearSelection();
      for (final (i, e) in picked.indexed) {
        final card = BoardCard(
          id: store.newId(),
          kind: CardKind.idea,
          entryId: e.id,
          x: at.dx + i % cols * (size.width + gap),
          y: at.dy + i ~/ cols * (size.height + gap),
        );
        b.cards.add(card);
        sel.add(card.id);
      }
      _reveal(at & block);
    });
    _touch(b);
  }

  /// Schiebt [r] ins Bild, falls es hinausragt, und zoomt dafür notfalls heraus.
  void _reveal(Rect r) {
    final seen = _toCanvas(Offset.zero) & (canvasSize / zoom);
    if (seen.contains(r.topLeft) && seen.contains(r.bottomRight)) return;
    zoom = math.min(zoom, math.min(canvasSize.width / (r.width + 80), canvasSize.height / (r.height + 80))).clamp(.25, 2.5).toDouble();
    pan = canvasSize.center(Offset.zero) - r.center * zoom;
  }

  /// Kategorie für neue Ideen im Storyboard: die der zuletzt aufs Board gelegten Idee.
  Future<String> _newIdeaCategory(Board b, AppStore store) async {
    final world = store.boardWorld(b);
    for (final c in b.cards.reversed) {
      if (c.kind != CardKind.idea || c.entryId == null) continue;
      final e = store.entry(c.entryId!);
      if (e != null && !e.deleted && store.category(e.categoryId) != null && store.worldOfEntry(e) == world) return e.categoryId;
    }
    return store.newIdeaCategoryIn(world);
  }

  /// Legt eine neue Idee direkt auf dem Board an (Mitte der Karte bei [at]) und öffnet das Bearbeiten.
  Future<Entry> _createIdeaAt(Board b, Offset at) async {
    final store = AppScope.of(context);
    final e = await store.createEntry(await _newIdeaCategory(b, store));
    store.bornOnBoard(b, e);
    if (!mounted) return e;
    final card = BoardCard(
      id: store.newId(),
      kind: CardKind.idea,
      entryId: e.id,
      x: snapToGrid(at.dx - BoardCard.ideaSize.width / 2),
      y: snapToGrid(at.dy - BoardCard.ideaSize.height / 2),
    );
    setState(() {
      b.cards.add(card);
      _clearSelection();
      sel.add(card.id);
      panelOpen = true;
      focusTitleOf = card.id;
    });
    _touch(b);
    return e;
  }

  // ---- Dateien aus anderen Programmen ----

  /// Idee der Karte, auf die [at] zeigt; ohne [at] die der einzigen markierten Karte.
  Entry? _ideaFor(Board b, Offset? at) {
    final c = at == null
        ? (sel.length == 1 ? b.card(sel.first) : null)
        : b.cards.reversed.where((c) => !b.isHidden(c) && c.rect.contains(at)).firstOrNull;
    final e = c?.entryId == null ? null : AppScope.of(context).entry(c!.entryId!);
    return e == null || e.deleted ? null : e;
  }

  /// Stelle auf dem Board unter einer Stelle im Fenster.
  Offset _boardAt(Offset global) => _toCanvas((focus.context!.findRenderObject()! as RenderBox).globalToLocal(global));

  /// Auf eine Idee gezogen kommen die Dateien zu ihr, sonst entsteht an der Stelle eine neue.
  Future<void> _takeFiles(Board b, Incoming x, Offset? at) async {
    final e =
        _ideaFor(b, at) ?? await _createIdeaAt(b, at ?? (_freeSpot(b, BoardCard.ideaSize) & BoardCard.ideaSize).center);
    if (mounted) await addIncoming(context, e, x);
  }

  String _filesHint(Board b, Offset at) => switch (_ideaFor(b, at)) {
    final e? => tr('Zu „{0}“ hinzufügen', {'0': e.title.isEmpty ? tr('Ohne Titel') : e.title}),
    _ => tr('Neue Idee anlegen'),
  };

  Future<void> _addNote(Board b) async {
    final store = AppScope.of(context);
    final at = _freeSpot(b, BoardCard.noteSize);
    final card = BoardCard(id: store.newId(), kind: CardKind.note, text: tr('Neue Notiz'), x: at.dx, y: at.dy);
    setState(() {
      b.cards.add(card);
      _clearSelection();
      sel.add(card.id);
    });
    _touch(b);
  }

  static const _jumpColor = 0xFF15803D; // Grün aus der Palette

  /// Abzweig: neues oder bestehendes Board, in das die Geschichte von hier aus abzweigt.
  Future<void> _addBranch(Board b) async {
    final store = AppScope.of(context);
    final from = sel.length == 1 ? b.card(sel.first) : null;
    final suggestion = from == null ? tr('Abzweig aus {0}', {'0': b.name}) : tr('Abzweig: {0}', {'0': cardLabel(store, b, from)});
    final choice = await showDialog<_BranchChoice>(
      context: context,
      builder: (_) => _BranchDialog(board: b, suggestion: suggestion),
    );
    if (choice == null || !mounted) return;
    final target = choice.boardId != null
        ? store.board(choice.boardId!)
        : await store.createBoard(choice.name ?? suggestion, BoardTemplate.empty);
    if (target == null || !mounted) return;
    final at = from == null
        ? (_freeSpot(b, BoardCard.jumpSize) & BoardCard.jumpSize).center
        : Offset(from.center.dx, from.rect.bottom + 120);
    final card = BoardCard(
      id: store.newId(),
      kind: CardKind.branch,
      targetBoardId: target.id,
      x: snapToGrid(at.dx - BoardCard.jumpSize.width / 2),
      y: snapToGrid(at.dy - BoardCard.jumpSize.height / 2),
    );
    setState(() {
      b.cards.add(card);
      if (from != null) {
        b.lines.add(BoardLine(id: store.newId(), from: from.id, to: card.id, color: _jumpColor, style: LineStyle.dashed));
      }
      _clearSelection();
      sel.add(card.id);
    });
    _touch(b);
    // Im Abzweig-Board die Einstiegskarte setzen: Sie führt zurück zum Abzweig.
    if (!target.cards.any((c) => c.kind == CardKind.entry && c.targetBoardId == b.id)) {
      final xs = target.cards.isEmpty ? 40.0 : target.cards.map((c) => c.x).reduce(math.min) - 300;
      target.cards.add(BoardCard(
        id: store.newId(),
        kind: CardKind.entry,
        targetBoardId: b.id,
        targetCardId: from?.id ?? card.id,
        x: snapToGrid(xs),
        y: 60,
      ));
      store.touchBoard(target);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Abzweig nach „{0}“ angelegt. Doppelklick öffnet das Board.', {'0': target.name})),
      ));
    }
  }

  /// Rückkehr-Punkt: führt aus diesem Board zu einer Karte in einem anderen Board zurück.
  Future<void> _addReturn(Board b) async {
    final store = AppScope.of(context);
    final entry = b.cards.where((c) => c.kind == CardKind.entry && c.targetBoardId != null).firstOrNull;
    final picked = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _ReturnDialog(board: b, preferBoard: entry?.targetBoardId),
    );
    if (picked == null || !mounted) return;
    final from = sel.length == 1 ? b.card(sel.first) : null;
    final at = from == null
        ? (_freeSpot(b, BoardCard.jumpSize) & BoardCard.jumpSize).center
        : Offset(from.rect.right + 160, from.center.dy);
    final card = BoardCard(
      id: store.newId(),
      kind: CardKind.back,
      targetBoardId: picked.$1,
      targetCardId: picked.$2,
      x: snapToGrid(at.dx - BoardCard.jumpSize.width / 2),
      y: snapToGrid(at.dy - BoardCard.jumpSize.height / 2),
    );
    setState(() {
      b.cards.add(card);
      if (from != null) {
        b.lines.add(BoardLine(id: store.newId(), from: from.id, to: card.id, color: _jumpColor, style: LineStyle.dashed));
      }
      _clearSelection();
      sel.add(card.id);
    });
    _touch(b);
  }

  // ---- Freie Stellen ----
  // Karten im Abschnitt werden nicht mehr von selbst ausgerichtet (Rick 19.12.), nur mit „Angleichen“.
  /// Freie Stelle für ein neues Element nahe der Bildmitte (oder [near]): nicht auf Karten, nicht in Abschnitten.
  Offset _freeSpot(Board b, Size size, {Offset? near}) => freeSpot(size, near ?? _center, [
        for (final c in b.cards)
          if (!b.isHidden(c)) c.rect,
        for (final g in b.groups) g.shownRect,
      ]);

  // ---- Vorschau und Menüs ----
  Future<void> _preview(Board b, BoardCard c) async {
    if (!mounted) return;
    final edit = await showDialog<bool>(context: context, builder: (_) => _CardPreview(card: c));
    if (edit == true && mounted && b.card(c.id) != null) {
      setState(() {
        _clearSelection();
        sel.add(c.id);
        panelOpen = true;
      });
    }
  }

  Future<void> _cardMenu(Board b, BoardCard c, Offset global) async {
    if (!sel.contains(c.id)) {
      setState(() {
        _clearSelection();
        sel.add(c.id);
      });
    }
    final many = sel.length > 1;
    final v = await _menu(global, [
      if (!many && !c.isJump) (key: 'preview', icon: Icons.visibility_outlined, label: tr('Vorschau')),
      if (!many) (key: 'edit', icon: Icons.edit_outlined, label: tr('Bearbeiten')),
      if (!many && c.isJump && c.targetBoardId != null) (key: 'jump', icon: Icons.open_in_new, label: tr('Board öffnen')),
      (key: 'copy', icon: Icons.copy_outlined, label: tr('Kopieren (Strg+C)')),
      (key: 'dup', icon: Icons.control_point_duplicate, label: tr('Duplizieren (Strg+D)')),
      if (many) (key: 'arrange', icon: Icons.grid_view, label: tr('Angleichen (R)')),
      if (many) (key: 'group', icon: Icons.crop_free, label: tr('Umranden')),
      (key: 'remove', icon: Icons.delete_outline, label: tr('Vom Board nehmen')),
    ]);
    if (!mounted || v == null) return;
    switch (v) {
      case 'preview':
        await _preview(b, c);
      case 'edit':
        setState(() => panelOpen = true);
      case 'jump':
        _jumpTo(c.targetBoardId!, c.targetCardId);
      case 'copy':
        _copy(b);
      case 'dup':
        await _duplicate(b);
      case 'arrange':
        _arrange(b);
      case 'group':
        await _makeGroup(b);
      case 'remove':
        await _deleteSelection(b);
    }
  }

  /// Rechtsklick: Karte = ihr Menü, Abschnitt/Linie = bearbeiten, freie Fläche = Neues hier anlegen.
  Future<void> _secondary(Board b, Offset local, Offset global) async {
    if (connect) return;
    final pos = _toCanvas(local);
    final h = _hit(b, pos);
    switch (h.kind) {
      case _DragKind.card || _DragKind.cardResize:
        final c = b.card(h.id!);
        if (c != null) await _cardMenu(b, c, global);
      case _DragKind.group || _DragKind.resize:
        setState(() {
          _clearSelection();
          selGroup = h.id;
          panelOpen = true;
        });
      case _DragKind.line:
        setState(() {
          _clearSelection();
          selLine = h.id;
          panelOpen = true;
        });
      default:
        final v = await _menu(global, [
          (key: 'idea', icon: Icons.lightbulb_outline, label: tr('Neue Idee hier')),
          (key: 'note', icon: Icons.sticky_note_2_outlined, label: tr('Neue Notiz hier')),
          if (_clipboard != null) (key: 'paste', icon: Icons.content_paste, label: tr('Einfügen (Strg+V)')),
        ]);
        if (!mounted || v == null) return;
        switch (v) {
          case 'idea':
            await _createIdeaAt(b, pos);
          case 'note':
            final store = AppScope.of(context);
            final s = BoardCard.noteSize;
            final card = BoardCard(
              id: store.newId(),
              kind: CardKind.note,
              text: tr('Neue Notiz'),
              x: snapToGrid(pos.dx - s.width / 2),
              y: snapToGrid(pos.dy - s.height / 2),
            );
            setState(() {
              b.cards.add(card);
              _clearSelection();
              sel.add(card.id);
              panelOpen = true;
            });
            _touch(b);
          case 'paste':
            await _paste(b, near: pos);
        }
    }
  }

  Future<String?> _menu(Offset global, List<MenuEntry> items) => showIconMenu(context, global, items);

  // ---- Kopieren, Einfügen, Duplizieren ----
  /// Markierte Karten (ohne Einstiegskarten) samt den Linien zwischen ihnen.
  ({List<Map<String, dynamic>> cards, List<Map<String, dynamic>> lines})? _clipOf(Board b) {
    final cards = b.cards.where((c) => sel.contains(c.id) && c.kind != CardKind.entry).toList();
    if (cards.isEmpty) return null;
    final ids = cards.map((c) => c.id).toSet();
    return (
      cards: [for (final c in cards) jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>],
      lines: [
        for (final l in b.lines)
          if (ids.contains(l.from) && ids.contains(l.to)) jsonDecode(jsonEncode(l.toJson())) as Map<String, dynamic>,
      ],
    );
  }

  void _copy(Board b) {
    final clip = _clipOf(b);
    if (clip == null) return;
    _clipboard = clip;
    // Die Titel verdrängen, was dort lag. So erkennt Einfügen, was zuletzt kopiert wurde.
    if (Desktop.takesFiles) {
      final store = AppScope.of(context);
      final titles = [for (final c in b.cards) if (sel.contains(c.id)) cardLabel(store, b, c)];
      unawaited(Clipboard.setData(ClipboardData(text: titles.join('\n'))));
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(countLabel(clip.cards.length, tr('1 Karte kopiert.'), tr('{n} Karten kopiert.'))),
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _paste(Board b, {Offset? near}) async {
    final files = await Incoming.clipboard();
    if (!mounted) return;
    if (files != null) {
      if (files.usable(context)) await _takeFiles(b, files, near);
    } else if (_clipboard case final clip?) {
      await _insertClip(b, clip, near: near);
    }
  }

  /// Duplizieren: Kopie neben den markierten Karten (Zwischenablage bleibt, wie sie ist).
  Future<void> _duplicate(Board b) async {
    final clip = _clipOf(b);
    if (clip == null) return;
    final rects = b.cards.where((c) => sel.contains(c.id)).map((c) => c.rect);
    final box = rects.reduce((a, r) => a.expandToInclude(r));
    await _insertClip(b, clip, near: box.center);
  }

  /// Legt die Karten aus [clip] an einer freien Stelle ab (Anordnung bleibt). Liegt eine Idee schon auf
  /// diesem Board, entsteht eine Kopie der Idee (Titel, Text, Tags; ohne Anhänge).
  Future<void> _insertClip(
    Board b,
    ({List<Map<String, dynamic>> cards, List<Map<String, dynamic>> lines}) clip, {
    Offset? near,
  }) async {
    final store = AppScope.of(context);
    final cards = [for (final j in clip.cards) ?BoardCard.fromJson(jsonDecode(jsonEncode(j)))];
    if (cards.isEmpty) return;
    final box = cards.map((c) => c.rect).reduce((a, r) => a.expandToInclude(r));
    final at = _freeSpot(b, box.size, near: near);
    final move = at - box.topLeft;
    final onBoard = b.cards.map((c) => c.entryId).whereType<String>().toSet();
    final newIds = <String, String>{};
    final added = <BoardCard>[];
    for (final c in cards) {
      var entryId = c.entryId;
      final e = entryId == null ? null : store.entry(entryId);
      if (c.kind == CardKind.idea && e != null && !e.deleted && onBoard.contains(entryId)) {
        final copy = await store.createEntry(e.categoryId);
        copy
          ..title = e.title.trim().isEmpty ? '' : tr('{0} (Kopie)', {'0': e.title})
          ..text = e.text
          ..tags = [...e.tags];
        await store.saveEntry(copy);
        store.bornOnBoard(b, copy);
        entryId = copy.id;
      }
      final id = store.newId();
      newIds[c.id] = id;
      final j = c.toJson()
        ..['id'] = id
        ..['x'] = c.x + move.dx
        ..['y'] = c.y + move.dy;
      if (entryId != null) j['entryId'] = entryId;
      added.add(BoardCard.fromJson(j)!);
    }
    if (!mounted) return;
    setState(() {
      b.cards.addAll(added);
      for (final lj in clip.lines) {
        final l = BoardLine.fromJson(jsonDecode(jsonEncode(lj)));
        final from = newIds[l?.from], to = newIds[l?.to];
        if (l == null || from == null || to == null) continue;
        b.lines.add(BoardLine.fromJson({...l.toJson(), 'id': store.newId(), 'from': from, 'to': to})!);
      }
      _clearSelection();
      sel.addAll(added.map((c) => c.id));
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
    final at = _freeSpot(b, const Size(440, 300));
    final g = BoardGroup(
      id: AppScope.of(context).newId(),
      x: at.dx,
      y: at.dy,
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

  /// Angleichen: markierte Karten (oder alle im gewählten Abschnitt) bekommen die häufigste Größe
  /// und stehen in einem sauberen Raster, Reihenfolge wie vorher (zeilenweise).
  void _arrange(Board b) {
    final g = sel.length < 2 && selGroup != null ? b.group(selGroup!) : null;
    final cards = g != null ? b.membersOf(g) : b.cards.where((c) => sel.contains(c.id)).toList();
    if (cards.length < (g != null ? 1 : 2)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Zum Angleichen mehrere Karten oder einen Abschnitt auswählen.'))),
      );
      return;
    }
    final layout = arrangeCards(cards, area: g == null || g.collapsed ? null : g.rect);
    setState(() {
      for (final c in cards) {
        final r = layout.cards[c.id]!;
        c.x = r.left;
        c.y = r.top;
        final same = (r.width - c.defaultSize.width).abs() < 1 && (r.height - c.defaultSize.height).abs() < 1;
        c.w = same ? null : r.width;
        c.h = same ? null : r.height;
      }
      if (g != null && layout.area != null) {
        g.x = layout.area!.left;
        g.y = layout.area!.top;
        g.w = layout.area!.width;
        g.h = layout.area!.height;
      }
    });
    _touch(b);
  }

  Future<void> _deleteSelection(Board b) async {
    if (sel.isEmpty && selLine == null && selGroup == null) return;
    setState(() {
      b.cards.removeWhere((c) => sel.contains(c.id));
      b.lines.removeWhere((l) =>
          l.id == selLine || sel.contains(l.from) || sel.contains(l.to) || l.from == selGroup || l.to == selGroup);
      b.groups.removeWhere((g) => g.id == selGroup);
      _clearSelection();
      panelOpen = false;
    });
    _touch(b);
  }

  KeyEventResult _key(FocusNode _, KeyEvent e, Board b) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final kb = HardwareKeyboard.instance;
    // Buchstaben nach Tastaturbelegung: auf deutscher Tastatur ist Strg+Z die Taste mit dem Z.
    final ctrl = kb.isControlPressed || kb.isMetaPressed;
    if (ctrl && k == LogicalKeyboardKey.keyZ) {
      kb.isShiftPressed ? _redoStep(b) : _undoStep(b);
      return KeyEventResult.handled;
    }
    if (ctrl && k == LogicalKeyboardKey.keyY) {
      _redoStep(b);
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.delete) {
      _deleteSelection(b);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyS && ctrl) {
      _save();
      return KeyEventResult.handled;
    }
    if (ctrl && view == _View.board) {
      final action = switch (k) {
        LogicalKeyboardKey.keyC => () => _copy(b),
        LogicalKeyboardKey.keyV => () => _paste(b),
        LogicalKeyboardKey.keyD => () => _duplicate(b),
        LogicalKeyboardKey.keyA => () => setState(() {
              _clearSelection();
              sel.addAll(b.cards.where((c) => !b.isHidden(c)).map((c) => c.id));
            }),
        _ => null,
      };
      if (action != null) {
        action();
        return KeyEventResult.handled;
      }
    }
    if (!ctrl && !kb.isAltPressed && view == _View.board) {
      final action = _shortcuts(b)[k];
      if (action != null) {
        action();
        return KeyEventResult.handled;
      }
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

  /// Einfache Tastenkürzel (nur wenn die Fläche den Fokus hat, nicht beim Tippen).
  Map<LogicalKeyboardKey, VoidCallback> _shortcuts(Board b) => {
        LogicalKeyboardKey.keyI: () => _addIdeas(b),
        LogicalKeyboardKey.keyN: () => _addNote(b),
        LogicalKeyboardKey.keyV: () => setState(() {
              connect = !connect;
              from = null;
              if (connect) _clearSelection();
            }),
        LogicalKeyboardKey.keyU: () {
          if (sel.length >= 2) _makeGroup(b);
        },
        LogicalKeyboardKey.keyA: () => _addGroup(b),
        LogicalKeyboardKey.keyR: () => _arrange(b),
        LogicalKeyboardKey.keyF: () => _fit(b),
        LogicalKeyboardKey.add: () => _zoomBy(1.2),
        LogicalKeyboardKey.numpadAdd: () => _zoomBy(1.2),
        LogicalKeyboardKey.minus: () => _zoomBy(1 / 1.2),
        LogicalKeyboardKey.numpadSubtract: () => _zoomBy(1 / 1.2),
      };

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final b = _board(store);
    if (b == null) return _EmptyBoards(onCreated: (id) => widget.onBoard(id), onSection: widget.onSection);
    _histFor(b);
    if (_shownBoard != b.id) {
      // Board von außen gewechselt: das vorige nach Schalterstellung behandeln.
      final prev = _shownBoard;
      if (prev != null) {
        unawaited(_saveMode == false ? store.discardBoard(prev) : store.commitBoards());
        _saveMode = null;
      }
      _shownBoard = b.id;
      promptOpen = false;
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
    // In der Zeitleiste kein Bearbeitungsfeld (es ließe sich dort nicht schließen).
    // Karten bearbeiten nur auf Wunsch (Rechtsklick bzw. Halten: „Bearbeiten“); am PC bleibt die Leiste
    // für mehrere markierte Karten offen.
    final panel = view == _View.board && (panelOpen || promptOpen || (wide && sel.length > 1)) ? _panel(b, store) : null;
    // Handy: geht das Blatt auf, die Karte darüber sichtbar machen.
    final sheetOpen = !wide && panel != null;
    if (sheetOpen && !_sheetWasOpen) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _revealAboveSheet(b) : null);
    _sheetWasOpen = sheetOpen;
    final content = view == _View.board
        ? FileTarget(
            onFiles: (x, at) => _takeFiles(b, x, at == null ? null : _boardAt(at)),
            hint: (at) => _filesHint(b, _boardAt(at)),
            child: _canvas(b, store, p, wide),
          )
        : _TimelineView(
            board: b,
            selected: sel,
            onPick: (id) {
              // Karte im Board zeigen.
              _showAsBoard();
              _jumpTo(b.id, id);
            },
            onJump: (boardId, cardId) {
              _showAsBoard();
              _jumpTo(boardId, cardId);
            },
          );

    return Scaffold(
      backgroundColor: p.ground,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide || !_fullscreen) ...[
            _toolbar(b, store, p, wide),
            Divider(height: 1, color: p.line),
          ],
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
                          child: _PanelClose(onClose: _closePanel, child: panel),
                        ),
                    ],
                  )
                : Stack(
                    children: [
                      Positioned.fill(child: content),
                      if (panel != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LayoutBuilder(
                            builder: (context, _) => _phoneSheet(p, panel, canvasSize.height),
                          ),
                        ),
                      if (_fullscreen && view == _View.timeline)
                        Positioned(
                          right: 8,
                          top: 8,
                          child: _floatBox(p, _floatBtn(p, Icons.close_fullscreen, tr('Vollbild beenden'), () => _setFullscreen(false))),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(Board b, AppStore store, Palette p, bool wide) {
    if (!wide) return _phoneBar(b, store, p);
    final isBoard = view == _View.board;
    Widget tool(String tip, IconData icon, String label, VoidCallback onTap) => Tooltip(
      message: tip,
      child: OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label)),
    );
    void toggle() => setState(() {
      connect = !connect;
      from = null;
      if (connect) _clearSelection();
    });
    return LayoutBuilder(
      builder: (context, box) {
        // Schmales Fenster: kurze Fassung, damit eine Zeile reicht und das Board den Platz bekommt.
        final roomy = box.maxWidth >= 1640;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
          child: IconButtonTheme(
            data: const IconButtonThemeData(style: ButtonStyle(visualDensity: VisualDensity.compact)),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: roomy ? 300 : 240),
                  child: _BoardMenu(
                    board: b,
                    onBoard: _switchBoard,
                    onPrompt: () => setState(() {
                      promptOpen = true;
                      _clearSelection();
                    }),
                  ),
                ),
                SaveSwitch(
                  on: _saveMode ?? false,
                  dirty: store.isBoardDirty(b.id),
                  compact: !roomy,
                  onChanged: (v) => _setSaveMode(b, v),
                ),
                _viewSwitch(roomy),
                if (isBoard) ...[
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: tr('Rückgängig (Strg+Z)'),
                      onPressed: _undo.isEmpty ? null : () => _undoStep(b),
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: tr('Wiederholen (Strg+Y)'),
                      onPressed: _redo.isEmpty ? null : () => _redoStep(b),
                      icon: const Icon(Icons.redo),
                    ),
                  ]),
                  tool(tr('Idee hinzufügen (I)'), Icons.add, tr('Idee'), () => _addIdeas(b)),
                  tool(tr('Notiz hinzufügen (N)'), Icons.sticky_note_2_outlined, tr('Notiz'), () => _addNote(b)),
                  Tooltip(
                    message: connect ? tr('Verbinden beenden') : tr('Karten oder Abschnitte verbinden (V)'),
                    child: connect
                        ? (roomy
                            ? FilledButton.icon(onPressed: toggle, icon: const Icon(Icons.check, size: 18), label: Text(tr('Fertig')))
                            : FilledButton(onPressed: toggle, child: const Icon(Icons.check, size: 18)))
                        : (roomy
                            ? OutlinedButton.icon(onPressed: toggle, icon: const Icon(Icons.timeline, size: 18), label: Text(tr('Verbinden')))
                            : OutlinedButton(onPressed: toggle, child: const Icon(Icons.timeline, size: 18))),
                  ),
                  _colorMenu(p),
                  ZoomButtons(
                    onZoom: _zoomBy,
                    onFit: () => _fit(b),
                    label: roomy ? ValueListenableBuilder(valueListenable: _tick, builder: (context, _, _) => ZoomButtons.percent(context, zoom)) : null,
                  ),
                ],
                if (roomy && widget.onSection != null) WorldViewButtons(onSection: widget.onSection!),
                _moreMenu(b, store, wide: true, views: !roomy),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Farbe für neue Linien und Abschnitte: ein Punkt, der die Palette aufklappt.
  Widget _colorMenu(Palette p) => PopupMenuButton<void>(
    tooltip: tr('Farbe für neue Linien und Abschnitte'),
    icon: _colorDot(p),
    itemBuilder: (menu) => [
      PopupMenuItem(
        enabled: false,
        child: _Swatches(
          selected: color,
          onPick: (c) {
            setState(() => color = c);
            Navigator.pop(menu);
          },
          size: 28,
        ),
      ),
    ],
  );

  Widget _colorDot(Palette p) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: p.category(color),
      shape: BoxShape.circle,
      border: Border.all(color: p.line, width: 2),
    ),
  );

  Widget _viewSwitch(bool wide) => SegmentedButton<_View>(
    showSelectedIcon: false,
    segments: [
      ButtonSegment(
        value: _View.board,
        tooltip: wide ? null : tr('Board'),
        label: wide ? Text(tr('Board')) : null,
        icon: const Icon(Icons.dashboard_customize_outlined, size: 18),
      ),
      ButtonSegment(
        value: _View.timeline,
        tooltip: wide ? null : tr('Zeitleiste'),
        label: wide ? Text(tr('Zeitleiste')) : null,
        icon: const Icon(Icons.view_timeline_outlined, size: 18),
      ),
    ],
    selected: {view},
    onSelectionChanged: (v) => setState(() {
      view = v.first;
      if (_store != null) ViewMemory.of(_store!).boardAsTimeline = view == _View.timeline;
      connect = false;
      from = null;
      // Bearbeitungsfeld schließen, es gehört zur Board-Ansicht.
      if (view == _View.timeline) {
        panelOpen = false;
        promptOpen = false;
      }
    }),
  );

  // ---- Handy: eine Kopfzeile, schwebende Werkzeuge, Auswahlleiste, Blatt von unten ----

  /// Werkzeugleiste unten eingeklappt (nur ein kleiner Knopf).
  bool toolsCollapsed = false;

  /// Höhe des Bearbeiten-Blatts als Anteil der Fläche (ziehbar).
  double _sheetFrac = .45;
  bool _sheetWasOpen = false;

  bool get _fullscreen => widget.fullscreen;

  void _setFullscreen(bool v) => widget.onFullscreen?.call(v);

  Widget _phoneBar(Board b, AppStore store, Palette p) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 0, 4),
    child: Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: _BoardMenu(
              board: b,
              compact: true,
              onBoard: _switchBoard,
              onPrompt: () => setState(() {
                promptOpen = true;
                _clearSelection();
              }),
            ),
          ),
        ),
        SaveSwitch(on: _saveMode ?? false, dirty: store.isBoardDirty(b.id), compact: true, onChanged: (v) => _setSaveMode(b, v)),
        const SizedBox(width: 4),
        _viewSwitch(false),
        _moreMenu(b, store, wide: false),
      ],
    ),
  );

  /// „Mehr“: was man seltener braucht. [views]: auch Beziehungsnetz, Welt-Zeitleiste und Landkarten.
  Widget _moreMenu(Board b, AppStore store, {required bool wide, bool views = true}) {
    final isBoard = view == _View.board;
    PopupMenuItem<String> item(String v, IconData i, String t, {bool enabled = true, String? key}) => PopupMenuItem(
      value: v,
      enabled: enabled,
      child: ListTile(
        enabled: enabled,
        leading: Icon(i),
        title: Text(t),
        trailing: wide && key != null ? Text(key) : null,
        contentPadding: EdgeInsets.zero,
        dense: true,
      ),
    );
    final groups = [
      [
        if (isBoard) ...[
          item('section', Icons.add_box_outlined, tr('Abschnitt'), key: 'A'),
          if (wide) ...[
            item('frame', Icons.crop_free, tr('Umranden'), enabled: sel.length >= 2, key: 'U'),
            item('arrange', Icons.grid_view, tr('Angleichen'), enabled: sel.length >= 2 || selGroup != null, key: 'R'),
          ],
          item('branch', Icons.call_split, tr('Abzweig')),
          item('back', Icons.u_turn_left, tr('Rückkehr-Punkt'), enabled: store.boards.length > 1),
          if (wide)
            item('multi', multi ? Icons.check_box_outlined : Icons.check_box_outline_blank, tr('Mehrere Karten auswählen'), key: tr('Umschalt'))
          else
            item('fit', Icons.fit_screen_outlined, tr('Alles zeigen')),
        ],
      ],
      [
        if (views && widget.onSection != null) ...[
          item('relations', Icons.hub_outlined, tr('Beziehungsnetz')),
          item('timeline', Icons.timeline_outlined, tr('Welt-Zeitleiste')),
          item('maps', Icons.map_outlined, tr('Landkarten')),
        ],
      ],
      [
        if (widget.onFullscreen != null)
          item('full', _fullscreen ? Icons.close_fullscreen : Icons.open_in_full, _fullscreen ? tr('Vollbild beenden') : tr('Vollbild')),
        if (!wide && widget.onSection != null) item('settings', Icons.settings_outlined, tr('Einstellungen')),
      ],
    ].where((g) => g.isNotEmpty).toList();
    if (groups.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      tooltip: tr('Mehr'),
      icon: const Icon(Icons.more_vert),
      onSelected: (v) => switch (v) {
        'section' => _addGroup(b),
        'frame' => _makeGroup(b),
        'arrange' => _arrange(b),
        'branch' => _addBranch(b),
        'back' => _addReturn(b),
        'multi' => setState(() => multi = !multi),
        'fit' => _fit(b),
        'relations' => widget.onSection?.call(Section.relations),
        'timeline' => widget.onSection?.call(Section.timeline),
        'maps' => widget.onSection?.call(Section.maps),
        'full' => _setFullscreen(!_fullscreen),
        'settings' => widget.onSection?.call(Section.settings),
        _ => null,
      },
      itemBuilder: (_) => [
        for (final (i, g) in groups.indexed) ...[if (i > 0) const PopupMenuDivider(), ...g],
      ],
    );
  }

  /// Schwebende Leiste (Werkzeuge unten, Auswahl oben).
  Widget _floatBox(Palette p, Widget child) => Material(
    color: p.card,
    elevation: 4,
    shadowColor: Colors.black38,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.line)),
    child: Padding(padding: const EdgeInsets.all(2), child: child),
  );

  Widget _floatBtn(Palette p, IconData icon, String tip, VoidCallback? onTap, {bool active = false}) => IconButton(
    tooltip: tip,
    onPressed: onTap,
    isSelected: active,
    constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
    padding: EdgeInsets.zero,
    style: active ? IconButton.styleFrom(backgroundColor: p.hover) : null,
    icon: Icon(icon, size: 22),
    selectedIcon: Icon(icon, size: 22, color: p.accent),
  );

  Widget _floatSep(Palette p) => Container(width: 1, height: 24, color: p.line, margin: const EdgeInsets.symmetric(horizontal: 2));

  void _pickColor() => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Farbe')),
      content: _Swatches(
        selected: color,
        onPick: (c) {
          setState(() => color = c);
          Navigator.pop(ctx);
        },
        size: 40,
      ),
    ),
  );

  Widget _dock(Board b, Palette p) {
    if (toolsCollapsed) {
      return _floatBox(p, _floatBtn(p, Icons.construction, tr('Werkzeuge zeigen'), () => setState(() => toolsCollapsed = false)));
    }
    return _floatBox(
      p,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _floatBtn(p, Icons.chevron_left, tr('Werkzeuge einklappen'), () => setState(() => toolsCollapsed = true)),
          _floatSep(p),
          _floatBtn(p, Icons.add, tr('Idee hinzufügen'), () => _addIdeas(b)),
          _floatBtn(p, Icons.sticky_note_2_outlined, tr('Notiz hinzufügen'), () => _addNote(b)),
          _floatBtn(
            p,
            connect ? Icons.check : Icons.timeline,
            connect ? tr('Verbinden beenden') : tr('Verbinden'),
            () => setState(() {
              connect = !connect;
              from = null;
              if (connect) _clearSelection();
            }),
            active: connect,
          ),
          _floatBtn(
            p,
            Icons.library_add_check_outlined,
            multi ? tr('Mehrfachauswahl aus') : tr('Mehrere Karten auswählen'),
            () => setState(() => multi = !multi),
            active: multi,
          ),
          IconButton(
            tooltip: tr('Farbe für neue Linien und Abschnitte'),
            onPressed: _pickColor,
            constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
            padding: EdgeInsets.zero,
            icon: _colorDot(p),
          ),
          _floatSep(p),
          _floatBtn(p, Icons.undo, tr('Rückgängig'), _undo.isEmpty ? null : () => _undoStep(b)),
          _floatBtn(p, Icons.redo, tr('Wiederholen'), _redo.isEmpty ? null : () => _redoStep(b)),
        ],
      ),
    );
  }

  /// Aktionen für das Markierte (nur solange etwas markiert ist).
  Widget? _selBar(Board b, Palette p) {
    if (panelOpen || connect) return null;
    if (sel.isEmpty && selGroup == null && selLine == null) return null;
    final one = sel.length + (selGroup != null ? 1 : 0) + (selLine != null ? 1 : 0) == 1;
    return _floatBox(
      p,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sel.length > 1)
            Padding(
              padding: const EdgeInsets.only(left: 10, right: 4),
              child: Text('${sel.length}', style: TextStyle(fontSize: 13, color: p.muted)),
            ),
          if (one) _floatBtn(p, Icons.edit_outlined, tr('Bearbeiten'), () => setState(() => panelOpen = true)),
          if (sel.length >= 2) _floatBtn(p, Icons.crop_free, tr('Umranden'), () => _makeGroup(b)),
          if (sel.length >= 2 || selGroup != null) _floatBtn(p, Icons.grid_view, tr('Angleichen'), () => _arrange(b)),
          if (sel.isNotEmpty) _floatBtn(p, Icons.control_point_duplicate, tr('Duplizieren'), () => _duplicate(b)),
          _floatBtn(p, Icons.delete_outline, tr('Vom Board nehmen'), () => _deleteSelection(b)),
          _floatSep(p),
          _floatBtn(p, Icons.close, tr('Auswahl aufheben'), () => setState(() {
            _clearSelection();
            multi = false;
          })),
        ],
      ),
    );
  }

  void _closePanel() {
    setState(() {
      panelOpen = false;
      promptOpen = false;
      // Für mehrere markierte Karten geht das Feld von selbst auf.
      if (sel.length > 1) _clearSelection();
    });
    focus.requestFocus();
  }

  /// Bearbeiten-Blatt am Handy: von unten, am Griff hoch- und runterziehbar.
  Widget _phoneSheet(Palette p, Widget panel, double height) => Material(
    color: p.card,
    elevation: 8,
    shadowColor: Colors.black45,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      height: height * _sheetFrac,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (d) => setState(() => _sheetFrac = (_sheetFrac - d.delta.dy / height).clamp(.25, .92)),
            child: SizedBox(
              height: 40,
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  Positioned(
                    right: 4,
                    top: 0,
                    bottom: 0,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('Schließen'),
                      onPressed: _closePanel,
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(context: context, removeTop: true, child: panel),
          ),
        ],
      ),
    ),
  );

  /// Blatt geht auf: die markierte Karte in den freien Bereich darüber schieben.
  void _revealAboveSheet(Board b) {
    final card = sel.length == 1 ? b.card(sel.first) : null;
    if (card == null) return;
    final free = canvasSize.height * (1 - _sheetFrac);
    final r = card.rect;
    final top = pan.dy + r.top * zoom, bottom = pan.dy + r.bottom * zoom;
    if (top >= 8 && bottom <= free - 8) return;
    final target = (free - r.height * zoom) / 2;
    pan = Offset(pan.dx, pan.dy + (target.clamp(8.0, double.infinity) - top));
    _redraw();
  }

  // Allgemeine Tipps unten blenden nach ein paar Sekunden aus, damit sie keine Karten verdecken.
  // Hinweise, die gerade gebraucht werden (Verbinden, Herausziehen, Markieren), bleiben stehen.
  String? _hintShown;
  DateTime _hintSince = DateTime(2000);
  Timer? _hintTimer;
  static const _hintTime = Duration(seconds: 6);

  bool _hintVisible(Board b) {
    final text = _hint(b);
    if (resist != null || connect || sel.length > 1 || (b.cards.isEmpty && b.groups.isEmpty)) return true;
    if (text != _hintShown) {
      _hintShown = text;
      _hintSince = DateTime.now();
      _hintTimer?.cancel();
      _hintTimer = Timer(_hintTime, () {
        if (mounted) _redraw();
      });
    }
    return DateTime.now().difference(_hintSince) < _hintTime;
  }

  String _hint(Board b) {
    final resistG = resist == null ? null : b.group(resist!);
    return resistG != null
        ? tr('Weiter ziehen nimmt die Karte aus „{0}“.', {'0': resistG.title})
        : connect
        ? (from == null ? tr('Verbinden: Karte oder Abschnitt antippen.') : tr('Jetzt das Ziel antippen.'))
        : sel.length > 1
        ? tr('{0} Karten markiert: „Umranden“ macht einen Abschnitt daraus.', {'0': sel.length})
        : b.cards.isEmpty && b.groups.isEmpty
        ? tr('Leg mit „Idee“ oder „Notiz“ die ersten Karten an.')
        : canvasSize.width < 600
        ? (sel.length == 1
            ? tr('Tippen: Vorschau · Halten: Menü · Punkt rechts unten: Größe')
            : tr('Halten + ziehen: verschieben · Doppeltipp: neue Idee · zwei Finger: zoomen'))
        : tr('Klick: Vorschau · Rechtsklick: Menü · Umschalt + Ziehen: Rahmen · Mausrad: zoomen');
  }

  Widget _canvas(Board b, AppStore store, Palette p, bool wide) {
    return Focus(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: (n, e) => _key(n, e, b),
      child: LayoutBuilder(
        builder: (context, box) {
          canvasSize = box.biggest;
          if (shownId != b.id) {
            // Jedes Board merkt sich Ausschnitt und Zoom; beim ersten Öffnen wird alles gezeigt.
            _rememberView();
            shownId = b.id;
            final v = ViewMemory.of(store).canvas[b.id];
            if (pendingFocus != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _focusPending());
            } else if (v != null) {
              pan = v.pan;
              zoom = v.zoom;
              // Die Zoomstufe in der Leiste ist da schon aufgebaut.
              WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _redraw() : null);
            } else {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _fit(b);
              });
            }
          }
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
                    // Touchpad (vor allem Windows): zwei Finger auseinander/zusammen = zoomen, zwei Finger schieben = verschieben.
                    onPointerPanZoomStart: _padStart,
                    onPointerPanZoomUpdate: _padUpdate,
                    onPointerPanZoomEnd: _padEnd,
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
                          // Auswahlrahmen (Umschalt + Ziehen).
                          Positioned.fill(
                            child: IgnorePointer(
                              child: ValueListenableBuilder(
                                valueListenable: _tick,
                                builder: (context, _, _) {
                                  final r = selRect;
                                  if (r == null) return const SizedBox.shrink();
                                  return Stack(children: [
                                    Positioned.fromRect(
                                      rect: Rect.fromPoints(pan + r.topLeft * zoom, pan + r.bottomRight * zoom),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: p.accent.withValues(alpha: .08),
                                          border: Border.all(color: p.accent),
                                        ),
                                      ),
                                    ),
                                  ]);
                                },
                              ),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            bottom: wide ? 12 : 62,
                            right: 12,
                            child: IgnorePointer(
                              child: Align(
                                alignment: wide ? Alignment.bottomLeft : Alignment.bottomCenter,
                                child: ValueListenableBuilder(
                                  valueListenable: _tick,
                                  builder: (context, _, _) => AnimatedOpacity(
                                    opacity: _hintVisible(b) ? 1 : 0,
                                    duration: const Duration(milliseconds: 400),
                                    child: Container(
                                      padding: wide
                                          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                                          : const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: p.card.withValues(alpha: .92),
                                        borderRadius: BorderRadius.circular(wide ? 10 : 999),
                                        border: Border.all(color: p.line),
                                      ),
                                      child: Text(
                                        _hint(b),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: wide ? 13 : 11.5, color: p.muted),
                                      ),
                                    ),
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
                // Handy: Leisten außerhalb der Fläche, damit das Antippen nicht gleichzeitig die Auswahl aufhebt.
                if (!wide) ...[
                  if (_selBar(b, p) case final bar?)
                    Positioned(
                      top: 8,
                      left: _fullscreen ? 56 : 8,
                      right: _fullscreen ? 56 : 8,
                      child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: bar)),
                    ),
                  if (!panelOpen && !promptOpen)
                    Positioned(
                      left: toolsCollapsed ? 10 : 8,
                      right: toolsCollapsed ? null : 8,
                      bottom: 10,
                      child: toolsCollapsed ? _dock(b, p) : Center(child: FittedBox(fit: BoxFit.scaleDown, child: _dock(b, p))),
                    ),
                  if (_fullscreen)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: _floatBox(p, _floatBtn(p, Icons.close_fullscreen, tr('Vollbild beenden'), () => _setFullscreen(false))),
                    ),
                ],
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
    // Weit herausgezoomt: Karten zeigen nur den Titel, dafür groß (Stufen, damit beim Zoomen
    // nicht jede Karte bei jedem Bild neu aufgebaut wird).
    final overview = zoom < _overviewZoom ? (zoom * 20).round() / 20 : 0.0;
    final zoomStep = (zoom * 20).round();
    // Weit hineingezoomt: Ideen-Karten zeigen statt Kategorie und Tags den Text der Idee.
    final detail = zoom >= _detailZoom;
    for (final g in b.groups) {
      (_movingGroups.contains(g.id) ? lower : out).add(
        _GroupView(group: g, selected: selGroup == g.id || from == g.id, resisting: resist == g.id, count: counts[g.id] ?? 0, overview: overview),
      );
    }
    final segments = <(BoardLine, Offset, Offset)>[], movingSegments = <(BoardLine, Offset, Offset)>[];
    final groupById = {for (final g in b.groups) g.id: g};
    Rect? end(String id) {
      final c = cardById[id];
      if (c != null) return visible(c);
      return groupById[id]?.shownRect;
    }

    for (final l in b.lines) {
      final a = cardById[l.from], c = cardById[l.to];
      if (a != null && c != null) {
        final ga = groupOf[a.id], gc = groupOf[c.id];
        if (ga != null && ga.collapsed && ga.id == gc?.id) continue;
      }
      final ra = end(l.from), rc = end(l.to);
      if (ra == null || rc == null) continue;
      final moving = _movingCards.contains(l.from) || _movingCards.contains(l.to) ||
          _movingGroups.contains(l.from) || _movingGroups.contains(l.to);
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
      final returns = _returnsTo(store, b)[c.id] ?? const <String>[];
      final signature = (store.version, c.kind, c.text, c.entryId, c.size, groupColor, selected, connectFrom, p.dark,
          overview, detail, returns.join('|'), selected && sel.length == 1 ? zoomStep : 0);
      final cached = _cardCache[c.id];
      final Widget child;
      if (cached != null && cached.$1 == signature) {
        child = cached.$2;
      } else {
        child = RepaintBoundary(
          key: ValueKey(c.id),
          child: _CardView(
            card: c,
            groupColor: groupColor,
            selected: selected,
            connectFrom: connectFrom,
            overview: overview,
            detail: detail,
            returns: returns,
            handle: selected && sel.length == 1 ? 1 / zoom : null,
          ),
        );
        _cardCache[c.id] = (signature, child);
      }
      (_movingCards.contains(c.id) ? upper : out).add(Positioned(left: c.x, top: c.y, child: child));
    }
    _cardCache.removeWhere((id, _) => !seen.contains(id));
    return (lower: lower, static: out, upper: upper);
  }

  static const _overviewZoom = .6;
  static const _detailZoom = 1.2;

  /// Rückkehr-Punkte aus anderen Boards, die auf Karten dieses Boards zeigen (Karte → Boardnamen).
  Map<String, List<String>> _returnsTo(AppStore store, Board b) {
    final key = (store.version, b.id);
    if (_returnsKey == key) return _returnsCache;
    final out = <String, List<String>>{};
    for (final o in store.boards) {
      if (o.id == b.id) continue;
      for (final c in o.cards) {
        if (c.kind == CardKind.back && c.targetBoardId == b.id && c.targetCardId != null) {
          (out[c.targetCardId!] ??= []).add(o.name);
        }
      }
    }
    _returnsKey = key;
    _returnsCache = out;
    return out;
  }

  Object? _returnsKey;
  Map<String, List<String>> _returnsCache = const {};

  Widget? _panel(Board b, AppStore store) {
    if (promptOpen && sel.isEmpty && selLine == null && selGroup == null) {
      return PromptPanel(board: b, onClose: () => setState(() => promptOpen = false));
    }
    if (sel.length > 1) {
      return _PanelFrame(
        children: [
          Text(tr('{0} Karten markiert', {'0': sel.length}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          FilledButton.icon(onPressed: () => _makeGroup(b), icon: const Icon(Icons.crop_free), label: Text(tr('Umranden'))),
          OutlinedButton.icon(
            onPressed: () => _arrange(b),
            icon: const Icon(Icons.grid_view, size: 18),
            label: Text(tr('Angleichen (R)')),
          ),
          OutlinedButton(onPressed: () => _deleteSelection(b), child: Text(tr('Alle vom Board nehmen'))),
        ],
      );
    }
    final card = sel.length == 1 ? b.card(sel.first) : null;
    if (card != null) {
      final fresh = focusTitleOf == card.id;
      return _CardPanel(
        key: ValueKey(card.id),
        board: b,
        card: card,
        onBoard: _switchBoard,
        onRemove: () => _deleteSelection(b),
        onChanged: () => _changedInPanel(b),
        focusTitle: fresh,
        onJump: _jumpTo,
        onClosed: () {
          if (focusTitleOf == card.id) focusTitleOf = null;
          // Frisch angelegte Idee ohne Inhalt: wieder wegräumen (wie beim Anlegen auf der Pinnwand).
          final e = card.entryId == null ? null : store.entry(card.entryId!);
          if (fresh && e != null && store.isDisposable(e, exceptCard: card.id)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                b.cards.removeWhere((c) => c.id == card.id);
                sel.remove(card.id);
              });
              store.touchBoard(b);
              store.deleteEntry(e);
            });
          }
        },
      );
    }
    final line = selLine == null ? null : b.lines.where((l) => l.id == selLine).firstOrNull;
    if (line != null) {
      return _LinePanel(
        key: ValueKey(line.id),
        board: b,
        line: line,
        onRemove: () => _deleteSelection(b),
        onChanged: () => _changedInPanel(b),
      );
    }
    final group = selGroup == null ? null : b.group(selGroup!);
    if (group != null) {
      return _GroupPanel(
        key: ValueKey(group.id),
        board: b,
        group: group,
        onRemove: () => _deleteSelection(b),
        onChanged: () => _changedInPanel(b),
        onArrange: () => _arrange(b),
      );
    }
    return null;
  }
}

// ---- Board-Auswahl, Anlegen, Umbenennen, Löschen ----
class _BoardMenu extends StatelessWidget {
  const _BoardMenu({required this.board, required this.onBoard, required this.onPrompt, this.compact = false});
  final Board board;
  final bool compact;
  final ValueChanged<String?> onBoard;
  final VoidCallback onPrompt;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    return PopupMenuButton<String>(
      tooltip: tr('Board wechseln'),
      onSelected: (v) async {
        switch (v) {
          case '+new':
            final id = await showNewBoardDialog(context);
            if (id != null) onBoard(id);
          case '+prompt':
            onPrompt();
          case '+export':
            await exportBoardFlow(context, board);
          case '+import':
            final id = await importBoardFlow(context);
            if (id != null) onBoard(id);
          case '+world':
            final w = await showDialog<String>(
              context: context,
              builder: (c) => SimpleDialog(
                title: Text(tr('Board in Welt verschieben')),
                children: [
                  for (final w in store.worlds)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(c, w.id),
                      child: Row(children: [
                        WorldDot(world: w),
                        const SizedBox(width: 10),
                        Expanded(child: Text(w.name)),
                        if (w.id == store.boardWorld(board)) const Icon(Icons.check, size: 18),
                      ]),
                    ),
                ],
              ),
            );
            if (w != null && w != store.boardWorld(board)) {
              if (w == defaultWorldId) {
                board.extra.remove('worldId');
              } else {
                board.extra['worldId'] = w;
              }
              await store.saveBoardProps(board, {'worldId'});
              store.currentWorldId = w;
            }
          case '+rename':
            final name = await _askName(context, tr('Board umbenennen'), board.name);
            if (name != null && name.trim().isNotEmpty) {
              board.name = name.trim();
              await store.saveBoardProps(board, {'name'});
            }
          case '+delete':
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(tr('„{0}“ löschen?', {'0': board.name})),
                content: Text(tr('Linien und Abschnitte werden gelöscht, die Ideen bleiben.')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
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
        PopupMenuItem(value: '+new', child: Text(tr('Neues Board …'))),
        PopupMenuItem(value: '+prompt', child: Text(tr('Als Prompt …'))),
        PopupMenuItem(value: '+export', child: Text(tr('Exportieren …'))),
        PopupMenuItem(value: '+import', child: Text(tr('Importieren …'))),
        PopupMenuItem(value: '+rename', child: Text(tr('Umbenennen …'))),
        if (store.hasSeveralWorlds) PopupMenuItem(value: '+world', child: Text(tr('In andere Welt …'))),
        PopupMenuItem(value: '+delete', child: Text(tr('Board löschen …'))),
      ],
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  board.name,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(fontSize: compact ? 18 : 26, fontWeight: FontWeight.w700, color: p.ink),
                ),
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
        decoration: InputDecoration(labelText: tr('Name')),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: Text(tr('Speichern'))),
      ],
    ),
  );
}

/// „Neues Board“ mit Name und Vorlage. Gibt die ID des neuen Boards zurück.
Future<String?> showNewBoardDialog(BuildContext context) async {
  final store = AppScope.of(context);
  final ctrl = TextEditingController(text: store.boards.isEmpty ? tr('Hauptstory') : '');
  var tpl = BoardTemplate.threeActs;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setLocal) {
        final p = Palette.of(c);
        return AlertDialog(
          title: Text(tr('Neues Board')),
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
                    decoration: InputDecoration(labelText: tr('Name'), hintText: tr('z. B. Hauptstory')),
                  ),
                  const SizedBox(height: 16),
                  Text(tr('Vorlage'), style: TextStyle(fontSize: 13, color: p.muted)),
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
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Anlegen'))),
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
  const _EmptyBoards({required this.onCreated, this.onSection});
  final ValueChanged<String> onCreated;
  final ValueChanged<Section>? onSection;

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
                  tr('Storyboard'),
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: p.ink),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('Lege Ideen als Karten ab, verbinde sie mit Linien und fasse Szenen in Abschnitten zusammen.'),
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
                  label: Text(tr('Erstes Board anlegen')),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () async {
                    final id = await importBoardFlow(context);
                    if (id != null) onCreated(id);
                  },
                  icon: const Icon(Icons.file_open_outlined),
                  label: Text(tr('Storyboard-Datei importieren')),
                ),
                if (onSection != null) ...[
                  const SizedBox(height: 16),
                  WorldViewButtons(onSection: onSection!),
                ],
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
  const _GroupView({required this.group, required this.selected, required this.resisting, required this.count, this.overview = 0});
  final BoardGroup group;
  final bool selected, resisting;
  final int count;

  /// > 0: weit herausgezoomt, Titel größer zeigen.
  final double overview;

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
          Positioned(
            left: 18,
            top: -16,
            child: overview > 0
                ? Transform.scale(scale: (.6 / overview).clamp(1.0, 3.0), alignment: Alignment.bottomLeft, child: tag)
                : tag,
          ),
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
  const _CardView({
    required this.card,
    required this.groupColor,
    required this.selected,
    required this.connectFrom,
    this.overview = 0,
    this.detail = false,
    this.returns = const [],
    this.handle,
  });
  final BoardCard card;
  final Color? groupColor;
  final bool selected, connectFrom;

  /// > 0: Übersicht bei diesem Zoom (nur großer Titel).
  final double overview;

  /// Hineingezoomt: Ideen-Karten zeigen den Text der Idee (klein, wird durch den Zoom lesbar).
  final bool detail;

  /// Namen der Boards, deren Rückkehr-Punkt hier endet.
  final List<String> returns;

  /// Griff zum Vergrößern zeigen (Wert = 1/Zoom, damit er auf dem Bildschirm gleich groß bleibt).
  final double? handle;

  static const jumpGreen = Color(0xFF15803D);

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final c = card;
    final note = c.kind == CardKind.note;
    final jump = c.isJump;
    final entry = c.entryId == null ? null : store.entry(c.entryId!);
    final missing = c.kind == CardKind.idea && (entry == null || entry.deleted);
    final noteBg = p.dark ? const Color(0xFF3A3218) : const Color(0xFFFEF3C7);
    final noteInk = p.dark ? const Color(0xFFFDE68A) : const Color(0xFF3D2F10);
    final green = p.category(jumpGreen.toARGB32());
    final jumpBg = p.dark ? const Color(0xFF16201A) : const Color(0xFFECFDF3);
    final border = jump
        ? green
        : groupColor ?? (note ? (p.dark ? const Color(0xFF5C4D1E) : const Color(0xFFF5D98A)) : p.line);
    final title = _title(store);
    Widget body;
    if (overview > 0) {
      // Übersicht: nur der Titel, so groß wie möglich, aber ohne Wörter mitten im Wort zu trennen.
      final style = DefaultTextStyle.of(context).style.merge(TextStyle(
        fontWeight: FontWeight.w700,
        height: 1.1,
        color: jump ? green : (note ? noteInk : (entry?.done ?? false) ? p.muted : p.ink),
      ));
      // Innenabstand 8 und Rahmen (bis 2) auf jeder Seite.
      final box = Size(c.size.width - 20, c.size.height - 20);
      final maxFs = (15 / overview).clamp(15.0, c.size.height * .42);
      // Mindestens etwa 7 Punkt auf dem Bildschirm; passt ein langes Wort auch so nicht, wird es getrennt.
      final fs = fitTitleSize(title, box, style,
          max: maxFs, min: math.min(maxFs, 7 / overview), scaler: MediaQuery.textScalerOf(context));
      body = Center(
        child: Text(
          title,
          maxLines: math.max(1, (box.height / (fs * 1.1)).floor()),
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: style.copyWith(fontSize: fs),
        ),
      );
    } else if (jump) {
      final (icon, kindLabel, sub) = switch (c.kind) {
        CardKind.branch => (Icons.call_split, tr('Abzweig'), _branchInfo(store)),
        CardKind.entry => (Icons.login, tr('Einstieg'), 'kommt von ${jumpTargetLabel(store, c)}'),
        _ => (Icons.u_turn_left, tr('Rückkehr'), tr('zurück zu {0}', {'0': jumpTargetLabel(store, c)})),
      };
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: green),
              const SizedBox(width: 5),
              Text(kindLabel, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: green)),
            ],
          ),
          const SizedBox(height: 4),
          if (c.kind == CardKind.branch)
            Text(title.replaceFirst(tr('Abzweig: '), ''),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.25, color: p.ink)),
          Expanded(
            child: Text(
              c.text.trim().isNotEmpty ? c.text.trim() : sub,
              overflow: TextOverflow.fade,
              style: TextStyle(fontSize: 12, height: 1.3, color: p.muted),
            ),
          ),
        ],
      );
    } else if (note) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Notiz'),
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
        child: Text(tr('Idee wurde gelöscht'), style: TextStyle(fontSize: 13, color: p.muted)),
      );
    } else if (detail) {
      // Hineingezoomt: Titel + möglichst viel Text, Kategorie und Tags weglassen.
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: p.ink,
              decoration: entry!.done ? TextDecoration.lineThrough : null,
              decorationColor: p.muted,
            ),
          ),
          if (entry.text.trim().isNotEmpty)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(entry.text.trim(),
                    overflow: TextOverflow.fade, style: TextStyle(fontSize: 10, height: 1.3, color: p.muted)),
              ),
            ),
        ],
      );
    } else {
      final cat = store.category(entry!.categoryId);
      final roomy = c.size.height >= 150;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cat != null) CategoryChip(name: cat.name, color: p.category(cat.color)),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: roomy ? 3 : 2,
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
          // Größere Karten zeigen auch den Anfang des Textes.
          if (roomy && entry.text.trim().isNotEmpty)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(entry.text.trim(),
                    overflow: TextOverflow.fade, style: TextStyle(fontSize: 12, height: 1.35, color: p.muted)),
              ),
            )
          else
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
    // Übersicht: Karten im Abschnitt als farbige Blöcke, damit die Abschnitte von weitem erkennbar sind.
    final bg = jump ? jumpBg : (note ? noteBg : p.card);
    final deco = BoxDecoration(
      color: overview > 0 && groupColor != null && !note && !jump ? Color.alphaBlend(groupColor!.withValues(alpha: .18), bg) : bg,
      borderRadius: BorderRadius.circular(14),
      border: jump ? null : Border.all(color: border, width: groupColor != null ? 2 : 1),
      boxShadow: shadow,
    );
    Widget view = Container(
      width: c.size.width,
      height: c.size.height,
      padding: overview > 0 ? const EdgeInsets.all(8) : const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: deco,
      child: body,
    );
    if (jump) view = CustomPaint(foregroundPainter: _DashedBorder(border), child: view);
    if (entry != null && entry.done) {
      view = Opacity(
        opacity: .6,
        child: ColorFiltered(colorFilter: greyscale, child: view),
      );
    }
    if (returns.isEmpty && handle == null) return view;
    return SizedBox(
      width: c.size.width,
      height: c.size.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          view,
          if (returns.isNotEmpty && overview == 0)
            Positioned(
              left: 10,
              top: c.size.height + 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: jumpBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: green)),
                child: Text(
                  tr('↩ Rückkehr aus {0}', {'0': returns.map(quote).join(', ')}),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: green),
                ),
              ),
            ),
          if (handle != null)
            Positioned(
              left: c.size.width - 11 * handle!,
              top: c.size.height - 11 * handle!,
              child: Container(
                width: 22 * handle!,
                height: 22 * handle!,
                decoration: BoxDecoration(
                  color: p.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.ground, width: 3 * handle!),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _title(AppStore store) {
    final c = card;
    switch (c.kind) {
      case CardKind.idea:
        final e = c.entryId == null ? null : store.entry(c.entryId!);
        if (e == null || e.deleted) return tr('Idee wurde gelöscht');
        return e.title.isEmpty ? tr('Ohne Titel') : e.title;
      case CardKind.note:
        return c.text.trim().isEmpty ? tr('Notiz') : c.text.trim().split('\n').first;
      case CardKind.branch:
        return tr('Abzweig: {0}', {'0': store.board(c.targetBoardId ?? '')?.name ?? tr('Board gibt es nicht mehr')});
      case CardKind.entry:
        return tr('Einstieg');
      case CardKind.back:
        return tr('Rückkehr');
    }
  }

  String _branchInfo(AppStore store) {
    final tb = card.targetBoardId == null ? null : store.board(card.targetBoardId!);
    if (tb == null) return tr('Das Board gibt es nicht mehr.');
    final n = tb.cards.where((x) => !x.isJump).length;
    final backs = tb.cards.where((x) => x.kind == CardKind.back).toList();
    final back = backs.isEmpty ? '' : tr(' · zurück bei {0}', {'0': backs.map((x) => quote(jumpTargetLabel(store, x).split(' › ').last)).join(', ')});
    return '${countLabel(n, tr('1 Karte'), tr('{n} Karten'))}$back';
  }
}

/// Gestrichelter Rand für Sprungkarten (Abzweig, Einstieg, Rückkehr).
class _DashedBorder extends CustomPainter {
  _DashedBorder(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(1), const Radius.circular(14)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 14) {
        canvas.drawPath(m.extractPath(d, math.min(d + 8, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder o) => o.color != color;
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

/// Bereich (Bildschirm plus Rand zum Verschieben) und Auflösung des Bildes beim Bewegen.
/// Schnell/Normal: halber Bildschirm Rand, höchstens 6 bzw. 12 Megapixel (bei großen Bildschirmen
/// unter der Bildschirmauflösung). Scharf: immer volle Auflösung, dafür kleinerer Rand (höchstens 32 MP).
(Rect, double) snapRegion(Rect view, double dpr, BoardQuality q) {
  final big = math.max(view.width, view.height);
  if (q != BoardQuality.sharp) {
    final region = view.inflate(big * .5);
    final cap = q == BoardQuality.fast ? 6e6 : 12e6;
    return (region, math.min(dpr, math.sqrt(cap / (region.width * region.height))));
  }
  const cap = 32e6;
  final px = dpr * dpr;
  // Rand m so wählen, dass (w + 2m)(h + 2m) * dpr² <= cap, höchstens ein Viertel Bildschirm.
  final w = view.width, h = view.height;
  final a = 4.0, b = 2 * (w + h), c = w * h - cap / px;
  var m = c >= 0 ? 0.0 : (-b + math.sqrt(b * b - 4 * a * c)) / (2 * a);
  m = math.min(m, big * .25);
  final region = view.inflate(m);
  return (region, math.min(dpr, math.sqrt(cap / (region.width * region.height))));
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
/// Vorschau einer Karte in der Bildmitte: Titel und ganzer Text, scrollbar. „Bearbeiten“ gibt true zurück.
class _CardPreview extends StatelessWidget {
  const _CardPreview({required this.card});
  final BoardCard card;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final c = card;
    final e = c.entryId == null ? null : store.entry(c.entryId!);
    final cat = e == null ? null : store.category(e.categoryId);
    final note = c.kind == CardKind.note;
    final title = note ? tr('Notiz') : (e == null || e.deleted ? tr('Idee wurde gelöscht') : (e.title.trim().isEmpty ? tr('Ohne Titel') : e.title.trim()));
    final text = note ? c.text.trim() : (e?.text.trim() ?? '');
    final live = e != null && !e.deleted && !note;
    final type = live ? store.typeOf(e) : null;
    final facts = live ? steckbriefFacts(context, e, (x) => openEntry(context, x)) : const <Widget>[];
    final rels = live ? store.relationsOf(e) : const <RelationView>[];
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 600, maxHeight: size.height * .75),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                if (type != null) ...[EntryAvatar(entry: e!, size: 52), const SizedBox(width: 14)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (cat != null || type != null) ...[
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        if (cat != null) CategoryChip(name: cat.name, color: p.category(cat.color)),
                        if (type != null) TypeChip(type: type),
                      ]),
                      const SizedBox(height: 8),
                    ],
                    Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, height: 1.25)),
                  ]),
                ),
              ]),
              if (e != null && e.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 4, runSpacing: 4, children: [for (final t in e.tags) TagChip(tag: t)]),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: Scrollbar(
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (facts.isNotEmpty) ...[...facts, const SizedBox(height: 12)],
                        if (e != null && !note && text.isNotEmpty)
                          LinkedText(entry: e, onName: (x) => openEntry(context, x), style: TextStyle(fontSize: 15, height: 1.45, color: p.ink))
                        else
                          SelectableText(
                            text.isEmpty ? tr('Kein Text.') : text,
                            style: TextStyle(fontSize: 15, height: 1.45, color: text.isEmpty ? p.muted : p.ink),
                          ),
                        if (rels.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(tr('Beziehungen'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted)),
                          const SizedBox(height: 6),
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final r in rels)
                              ActionChip(
                                avatar: CircleAvatar(radius: 5, backgroundColor: Color(relationKindColor(r.relation.kind))),
                                label: Text('${r.label}: ${r.other.title}'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => openEntry(context, r.other),
                              ),
                          ]),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Schließen'))),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tr('Bearbeiten')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// X oben rechts im Seitenfeld am PC (am Handy hat das Blatt sein eigenes).
class _PanelClose extends InheritedWidget {
  const _PanelClose({required this.onClose, required super.child});
  final VoidCallback onClose;

  @override
  bool updateShouldNotify(_PanelClose old) => false;
}

/// Seitenfeld: das erste Kind ist die Überschrift.
class _PanelFrame extends StatelessWidget {
  const _PanelFrame({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final close = context.dependOnInheritedWidgetOfExactType<_PanelClose>()?.onClose;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, close == null ? 20 : 12, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, w) in children.indexed)
            if (i > 0) ...[
              const SizedBox(height: 12),
              w,
            ] else if (close == null)
              w
            else
              Row(children: [
                Expanded(child: w),
                const SizedBox(width: 4),
                // Bündig mit den Feldern darunter.
                Transform.translate(
                  offset: const Offset(10, 0),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('Schließen'),
                    onPressed: close,
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ),
              ]),
        ],
      ),
    );
  }
}

/// Schalter „Speichern“: schaltet sich bei der ersten Änderung ein. Ausgeschaltet werden die
/// Änderungen beim Verlassen verworfen (das Board bleibt, wie es beim Öffnen war).
class SaveSwitch extends StatelessWidget {
  const SaveSwitch({super.key, required this.on, required this.dirty, required this.compact, required this.onChanged});
  final bool on, dirty, compact;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final tip = on
        ? tr('Änderungen werden beim Verlassen gespeichert (Strg+S speichert sofort).')
        : dirty
            ? tr('Änderungen werden beim Verlassen verworfen.')
            : tr('Schaltet sich bei der ersten Änderung ein. Aus = beim Verlassen verwerfen.');
    final sw = Switch(value: on, onChanged: onChanged);
    return Tooltip(
      message: tip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (compact)
            Icon(on ? Icons.save_outlined : Icons.save_as_outlined, size: 18, color: on ? p.ink : p.muted)
          else
            Text(on ? tr('Speichern') : (dirty ? tr('Verwerfen') : tr('Speichern')),
                style: TextStyle(fontSize: 13, color: on || !dirty ? p.ink : p.muted)),
          const SizedBox(width: 4),
          sw,
        ],
      ),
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
    this.focusTitle = false,
    this.onClosed,
    this.onJump,
  });
  final Board board;
  final BoardCard card;
  final ValueChanged<String?> onBoard;
  final VoidCallback onRemove, onChanged;

  /// Titelfeld gleich zum Tippen bereit (neu angelegte Idee).
  final bool focusTitle;

  /// Wird gerufen, wenn das Feld geschlossen wird.
  final VoidCallback? onClosed;

  /// Sprung zu einer Karte in einem anderen Board.
  final void Function(String boardId, String? cardId)? onJump;

  @override
  State<_CardPanel> createState() => _CardPanelState();
}

class _CardPanelState extends State<_CardPanel> {
  late final text = TextEditingController(text: widget.card.text);
  late AppStore store;

  /// Immer frisch aus der Datenhaltung (nach einem Abgleich ist es ein neues Objekt).
  Entry? get _entry => widget.card.entryId == null ? null : store.entry(widget.card.entryId!);

  /// Stand der Idee, den dieses Feld zuletzt gesehen bzw. gespeichert hat.
  String _knownTitle = '', _knownText = '';
  final ideaTitle = TextEditingController();
  late final ideaText = NameHighlightController(
    text: '',
    color: const Color(0xFF6366F1), // wird in build() auf die Akzentfarbe gesetzt
    hits: (t) {
      final e = _entry;
      if (e == null || e.noAutoNames) return const [];
      return store.nameMatcher(store.worldOfEntry(e)).find(t, exceptId: e.id);
    },
  );
  Timer? _debounce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
    _takeOver();
  }

  /// Wurde die Idee woanders geändert („Dateien & mehr“, Abgleich), den neuen Stand übernehmen,
  /// solange hier nichts getippt wurde. Vorher überschrieb das Feld ihn mit dem alten Text.
  void _takeOver() {
    final e = _entry;
    if (e == null) return;
    if (e.title != _knownTitle && ideaTitle.text == _knownTitle) ideaTitle.text = e.title;
    if (e.text != _knownText && ideaText.text == _knownText) ideaText.text = e.text;
    _knownTitle = e.title;
    _knownText = e.text;
  }

  Future<void> _chooseType(Entry e) async {
    final id = await pickType(context, current: e.typeId);
    if (id == null) return;
    e.typeId = id;
    await store.saveEntry(e);
    if (mounted) setState(() {});
  }

  /// Änderungen an der Idee kurz sammeln und dann speichern (nicht bei jedem Buchstaben).
  void _ideaChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _saveIdea);
  }

  Future<void> _saveIdea() async {
    _debounce?.cancel();
    final e = _entry;
    if (e == null || e.deleted) return;
    if (e.title == ideaTitle.text && e.text == ideaText.text) return;
    e
      ..title = _knownTitle = ideaTitle.text
      ..text = _knownText = ideaText.text;
    await store.saveEntry(e);
  }

  @override
  void dispose() {
    final pending = _debounce?.isActive ?? false;
    if (pending) _saveIdea();
    widget.onClosed?.call();
    text.dispose();
    ideaTitle.dispose();
    ideaText.dispose();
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
            tr('Notizkarte'),
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
          ),
          TextField(
            controller: text,
            minLines: 3,
            maxLines: 8,
            decoration: InputDecoration(labelText: tr('Text')),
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
                    content: Text(tr('„{0}“ ist jetzt eine Idee in „{1}“.', {'0': e.title, '1': store.category(e.categoryId)?.name ?? ''})),
                  ),
                );
              }
              widget.onChanged();
            },
            icon: const Icon(Icons.lightbulb_outline),
            label: Text(tr('In Idee umwandeln')),
          ),
          Text(
            tr('Erste Zeile wird Titel, der Rest Text.'),
            style: TextStyle(fontSize: 12, color: p.muted),
          ),
          OutlinedButton(onPressed: widget.onRemove, child: Text(tr('Vom Board nehmen'))),
        ],
      );
    }
    if (c.isJump) {
      final kind = switch (c.kind) {
        CardKind.branch => tr('Abzweig'),
        CardKind.entry => tr('Einstieg'),
        _ => tr('Rückkehr'),
      };
      final explain = switch (c.kind) {
        CardKind.branch => tr('Hier zweigt die Geschichte in ein eigenes Board ab.'),
        CardKind.entry => tr('Hier beginnt dieses Board. Die Karte führt zurück zum Abzweig.'),
        _ => tr('Hier führt die Geschichte zurück in ein anderes Board.'),
      };
      final tb = c.targetBoardId == null ? null : store.board(c.targetBoardId!);
      return _PanelFrame(
        children: [
          Text(kind, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink)),
          Text(explain, style: TextStyle(fontSize: 13, color: p.muted)),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.ground, borderRadius: BorderRadius.circular(10)),
            child: Text(c.kind == CardKind.branch ? (tb?.name ?? tr('Board gibt es nicht mehr')) : jumpTargetLabel(store, c),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink)),
          ),
          TextField(
            controller: text,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(labelText: tr('Beschriftung (optional)'), hintText: tr('z. B. Wenn der Held der Händlerin folgt')),
            onChanged: (v) {
              c.text = v;
              store.touchBoard(widget.board);
              widget.onChanged();
            },
          ),
          FilledButton.icon(
            onPressed: tb == null ? null : () => widget.onJump?.call(tb.id, c.targetCardId),
            icon: const Icon(Icons.arrow_forward),
            label: Text(c.kind == CardKind.branch ? tr('Board öffnen') : tr('Dorthin springen')),
          ),
          if (c.kind == CardKind.back)
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await showDialog<(String, String)>(
                  context: context,
                  builder: (_) => _ReturnDialog(board: widget.board, preferBoard: c.targetBoardId),
                );
                if (picked == null) return;
                setState(() {
                  c.targetBoardId = picked.$1;
                  c.targetCardId = picked.$2;
                });
                store.touchBoard(widget.board);
                widget.onChanged();
              },
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: Text(tr('Ziel ändern')),
            ),
          OutlinedButton(onPressed: widget.onRemove, child: Text(tr('Vom Board nehmen'))),
        ],
      );
    }
    final e = c.entryId == null ? null : store.entry(c.entryId!);
    if (e == null || e.deleted) {
      return _PanelFrame(
        children: [
          Text(tr('Diese Idee wurde gelöscht.'), style: TextStyle(fontSize: 15, color: p.muted)),
          OutlinedButton(onPressed: widget.onRemove, child: Text(tr('Karte entfernen'))),
        ],
      );
    }
    final cat = store.category(e.categoryId);
    final boards = store.boardsOfEntry(e.id);
    final dense = MediaQuery.sizeOf(context).width < 900;
    final type = store.typeOf(e);
    ideaText.color = p.accentText;
    Widget section(String s) => Text(s, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted));
    final panel = _PanelFrame(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(tr('Idee bearbeiten'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
            ),
            Text(
              (_debounce?.isActive ?? false) ? tr('speichert …') : tr('gespeichert'),
              style: TextStyle(fontSize: 12, color: p.muted),
            ),
          ],
        ),
        TextField(
          controller: ideaTitle,
          autofocus: widget.focusTitle,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: tr('Titel'), isDense: true),
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.ink),
          onChanged: (_) {
            _ideaChanged();
            setState(() {});
          },
          onSubmitted: (_) => _saveIdea(),
        ),
        DropdownButtonFormField<String>(
          initialValue: cat?.id,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Kategorie'), isDense: true),
          items: [
            for (final c in store.allCategories)
              DropdownMenuItem(value: c.id, child: CategoryChip(name: categoryLabel(store, c), color: p.category(c.color))),
          ],
          onChanged: (id) {
            if (id == null) return;
            e.categoryId = id;
            store.saveEntry(e);
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: type != null
              ? InkWell(borderRadius: BorderRadius.circular(99), onTap: () => _chooseType(e), child: TypeChip(type: type))
              : TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: p.muted, visualDensity: VisualDensity.compact),
                  onPressed: () => _chooseType(e),
                  icon: const Icon(Icons.badge_outlined, size: 16),
                  label: Text(tr('Typ'), style: const TextStyle(fontSize: 13)),
                ),
        ),
        TextField(
          controller: ideaText,
          minLines: dense ? 3 : 5,
          maxLines: dense ? 6 : 12,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(labelText: tr('Text'), alignLabelWithHint: true),
          style: TextStyle(fontSize: 14, height: 1.45, color: p.ink),
          onChanged: (_) {
            _ideaChanged();
            setState(() {});
          },
        ),
        RecognizedNames(entry: e, text: ideaText.text),
        TagEditor(entry: e),
        if (type != null) ...[section(tr('Steckbrief')), SteckbriefFields(entry: e, type: type)],
        if (type != null || store.relationsOf(e).isNotEmpty) ...[section(tr('Beziehungen')), RelationsList(entry: e)],
        if (e.files.any(isImageFile)) ImagePreviewGrid(entry: e),
        if (boards.length > 1)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.ground, borderRadius: BorderRadius.circular(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Liegt auf'),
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
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await _saveIdea();
                  if (context.mounted) await openEntry(context, e);
                },
                icon: const Icon(Icons.attach_file, size: 18),
                label: Text(e.files.isEmpty ? tr('Dateien & mehr') : tr('Dateien ({0}) & mehr', {'0': e.files.length})),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: widget.onRemove, child: Text(tr('Vom Board nehmen')))),
          ],
        ),
      ],
    );
    return FileTarget(
      onFiles: (x, _) => addIncoming(context, e, x),
      hint: (_) => tr('Zu dieser Idee hinzufügen'),
      paste: true,
      pasteInFields: true,
      child: panel,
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

  String _name(String id) {
    final c = widget.board.card(id);
    if (c != null) return cardLabel(store, widget.board, c);
    return widget.board.group(id)?.title ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final l = widget.line;
    return _PanelFrame(
      children: [
        Text(
          tr('Linie'),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
        ),
        Text(tr('Von „{0}“ zu „{1}“', {'0': _name(l.from), '1': _name(l.to)}), style: TextStyle(fontSize: 13, color: p.muted)),
        TextField(
          controller: label,
          decoration: InputDecoration(labelText: tr('Beschriftung'), hintText: tr('z. B. verrät')),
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
          title: Text(tr('Mit Pfeil (Richtung)')),
          value: l.arrow,
          onChanged: (v) => _set(() => l.arrow = v),
        ),
        OutlinedButton(
          onPressed: widget.onRemove,
          style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: Text(tr('Linie löschen')),
        ),
      ],
    );
  }
}

class _GroupPanel extends StatefulWidget {
  const _GroupPanel({
    super.key,
    required this.board,
    required this.group,
    required this.onRemove,
    required this.onChanged,
    required this.onArrange,
  });
  final Board board;
  final BoardGroup group;
  final VoidCallback onRemove, onChanged, onArrange;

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
          tr('Abschnitt'),
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink),
        ),
        TextField(
          controller: title,
          decoration: InputDecoration(labelText: tr('Titel')),
          onChanged: (v) {
            g.title = v;
            store.touchBoard(widget.board);
            widget.onChanged();
          },
        ),
        Text(tr('Farbe der Umrandung'), style: TextStyle(fontSize: 13, color: p.muted)),
        _Swatches(selected: g.color, onPick: (c) => _set(() => g.color = c), size: 34),
        Text(
          tr('{0} darin und wandern mit. Griff rechts unten ändert die Größe.', {'0': n == 1 ? tr('1 Karte liegt') : tr('{n} Karten liegen', {'n': n})}),
          style: TextStyle(fontSize: 13, color: p.muted),
        ),
        if (n >= 2 && !g.collapsed)
          OutlinedButton.icon(
            onPressed: widget.onArrange,
            icon: const Icon(Icons.grid_view, size: 18),
            label: Text(tr('Karten angleichen (R)')),
          ),
        OutlinedButton.icon(
          onPressed: () => _set(() => g.collapsed = !g.collapsed),
          icon: Icon(g.collapsed ? Icons.unfold_more : Icons.unfold_less),
          label: Text(g.collapsed ? tr('Aufklappen') : tr('Einklappen')),
        ),
        OutlinedButton(
          onPressed: widget.onRemove,
          style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          child: Text(tr('Umrandung entfernen (Karten bleiben)')),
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
            label: tr('Farbe'),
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

// ---- Ideen aufs Board legen ----
/// Gibt die gewählten Ideen zurück; leere Liste = „Neue Idee erstellen“, null = abgebrochen.
class _IdeaPicker extends StatefulWidget {
  const _IdeaPicker({required this.exclude});
  final Set<String> exclude;

  @override
  State<_IdeaPicker> createState() => _IdeaPickerState();
}

class _IdeaPickerState extends State<_IdeaPicker> {
  String q = '';
  final picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final free = store.worldEntries().where((e) => !widget.exclude.contains(e.id)).toList();
    // Nach Kategorien, damit sich auch eine ganze auf einmal nehmen lässt.
    final byCategory = <String, List<Entry>>{for (final c in store.categories) c.id: []};
    for (final e in free) {
      (byCategory[e.categoryId] ??= []).add(e);
    }
    final groups = {
      for (final MapEntry(:key, :value) in byCategory.entries) key: value.where((e) => matchesQuery(store.searchText(e), q)).toList(),
    }..removeWhere((_, list) => list.isEmpty);
    final rows = <(String, Entry?)>[
      for (final MapEntry(:key, :value) in groups.entries) ...[(key, null), for (final e in value) (key, e)],
    ];
    void toggle(Iterable<Entry> list, bool on) =>
        setState(() => on ? picked.addAll(list.map((e) => e.id)) : picked.removeAll(list.map((e) => e.id).toList()));

    Widget row(BuildContext context, int i) {
      final (id, e) = rows[i];
      if (e == null) {
        final c = store.category(id);
        final list = groups[id]!;
        final n = list.where((e) => picked.contains(e.id)).length;
        return ListTile(
          key: ValueKey(id),
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.only(left: 12, right: 8),
          minLeadingWidth: 12,
          leading: Icon(Icons.circle, size: 12, color: c == null ? p.muted : p.category(c.color)),
          title: Text(c?.name ?? tr('Ohne Kategorie'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
          trailing: Checkbox(
            tristate: true,
            value: n == 0 ? false : (n == list.length ? true : null),
            onChanged: (_) => toggle(list, n < list.length),
          ),
          onTap: () => toggle(list, n < list.length),
        );
      }
      final on = picked.contains(e.id);
      return ListTile(
        key: ValueKey(e.id),
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsets.only(left: 40, right: 8),
        title: Text(e.title.isEmpty ? tr('Ohne Titel') : e.title, style: const TextStyle(fontSize: 15)),
        subtitle: e.tags.isEmpty ? null : Text(e.tags.map((t) => '#$t').join(' ')),
        trailing: Checkbox(value: on, onChanged: (v) => toggle([e], v ?? false)),
        // Eine einzelne geht mit einem Tipp; sobald etwas angehakt ist, hakt auch ein Tipp auf die Zeile an.
        onTap: () => picked.isEmpty ? Navigator.pop(context, [e]) : toggle([e], !on),
      );
    }

    return AlertDialog(
      title: Text(tr('Ideen aufs Board legen')),
      content: SizedBox(
        width: 440,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), alignment: Alignment.centerLeft),
              onPressed: () => Navigator.pop(context, const <Entry>[]),
              icon: const Icon(Icons.add),
              label: Text(tr('Neue Idee erstellen')),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(tr('Oder bestehende antippen, mehrere anhaken:'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
            ),
            TextField(
              decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: tr('Ideen durchsuchen …')),
              onChanged: (v) => setState(() => q = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(tr('Keine passende Idee, die noch nicht auf dem Board liegt.'), style: TextStyle(color: p.muted)),
                    )
                  : ListView.builder(itemCount: rows.length, itemBuilder: row),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        if (picked.isNotEmpty)
          FilledButton(
            // In der Reihenfolge der Liste, auch was die Suche gerade ausblendet.
            onPressed: () => Navigator.pop(context, [
              for (final list in byCategory.values)
                for (final e in list)
                  if (picked.contains(e.id)) e,
            ]),
            child: Text(countLabel(picked.length, tr('1 Idee aufs Board'), tr('{n} Ideen aufs Board'))),
          ),
      ],
    );
  }
}

// ---- Zeitleiste ----
class _TimelineView extends StatelessWidget {
  const _TimelineView({required this.board, required this.selected, required this.onPick, required this.onJump});
  final Board board;
  final Set<String> selected;
  final ValueChanged<String> onPick;
  final void Function(String boardId, String? cardId) onJump;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final b = board;
    List<String> tagsOf(BoardCard c) =>
        c.kind == CardKind.idea && c.entryId != null ? (store.entry(c.entryId!)?.tags ?? const []) : const [];
    final used = store.tagCounts.keys.toSet();
    final t = buildTimeline(b, tagsOf, usedTags: used, boardOf: store.board);
    final allTags = {for (final c in b.cards) ...tagsOf(c)}.toList()..sort();
    final branchBoards = [
      for (final c in b.cards)
        if (c.kind == CardKind.branch && c.targetBoardId != null) ?store.board(c.targetBoardId!),
    ];
    const headW = 150.0, colW = 210.0;
    final green = p.category(_CardView.jumpGreen.toARGB32());
    Color rowColor(TimelineRow r) => r.isBranch ? green : (r.tag == null ? p.muted : (tagColorOf(context, r.tag!) ?? p.ink));

    String rowTitle(TimelineRow r) => r.isBranch ? r.board!.name : (r.tag == null ? tr('Weitere') : '#${r.tag}');
    String? rowNote(TimelineRow r, int ri) {
      if (r.from != null) return tr('zweigt ab von „{0}“', {'0': cardLabel(store, b, r.from!)});
      if (r.isBranch) return tr('Abzweig-Board');
      final first = t.cells[ri].indexWhere((c) => c.cards.isNotEmpty);
      if (first > 0 && t.columns[first].main != null) return tr('beginnt in „{0}“', {'0': t.columns[first].main!.title});
      return null;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tr('Spuren anzeigen:'), style: TextStyle(fontSize: 13, color: p.muted)),
            if (allTags.isEmpty && branchBoards.isEmpty)
              Text(tr('Noch keine Tags oder Abzweige auf diesem Board.'), style: TextStyle(fontSize: 13, color: p.muted)),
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
            for (final tb in branchBoards)
              FilterChip(
                avatar: Icon(Icons.call_split, size: 16, color: green),
                label: Text(tb.name),
                selected: !b.hiddenTracks.contains(tb.id),
                onSelected: (on) {
                  b.hiddenTracks = on ? b.hiddenTracks.where((x) => x != tb.id).toList() : [...b.hiddenTracks, tb.id];
                  store.touchBoard(b, notify: true);
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (b.cards.isEmpty)
          Text(
            tr('Noch keine Karten. Lege im Board Ideen in Abschnitte.'),
            style: TextStyle(fontSize: 14, color: p.muted),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(width: headW),
                    for (final col in t.columns)
                      SizedBox(
                        width: colW + 8,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8, right: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                decoration: BoxDecoration(
                                  color: col.main == null ? p.muted : p.category(col.main!.color),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  col.main?.title ?? tr('Ohne Abschnitt'),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.dark ? Colors.black : Colors.white),
                                ),
                              ),
                              if (col.groups.length > 1)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4, left: 4),
                                  child: Text(
                                    tr('mit {0}', {'0': col.groups.skip(1).map((g) => quote(g.title)).join(', ')}),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: p.muted),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                for (final (ri, row) in t.rows.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: headW,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10, right: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (row.isBranch) Icon(Icons.call_split, size: 15, color: green),
                                    if (row.isBranch) const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        rowTitle(row),
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: rowColor(row)),
                                      ),
                                    ),
                                  ],
                                ),
                                if (rowNote(row, ri) case final note?)
                                  Text(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.muted)),
                              ],
                            ),
                          ),
                        ),
                        for (var ci = 0; ci < t.columns.length; ci++)
                          Container(
                            width: colW,
                            margin: const EdgeInsets.only(right: 8),
                            constraints: const BoxConstraints(minHeight: 72),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: rowColor(row).withValues(alpha: .07),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final c in t.cells[ri][ci].cards)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: _TimelineCard(
                                      card: c,
                                      label: row.isBranch ? cardLabel(store, row.board!, c) : null,
                                      border: row.isBranch ? green : _groupBorder(b, c, p),
                                      selected: !row.isBranch && selected.contains(c.id),
                                      onTap: () => row.isBranch ? onJump(row.board!.id, c.id) : onPick(c.id),
                                    ),
                                  ),
                                if (t.cells[ri][ci].more > 0)
                                  TextButton(
                                    onPressed: () => onJump(row.board!.id, null),
                                    child: Text(tr('+ {0} weitere im Abzweig-Board', {'0': t.cells[ri][ci].more})),
                                  ),
                                if (t.cells[ri][ci].returnsTo case final back?)
                                  InkWell(
                                    onTap: () => onPick(back.id),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: green),
                                      ),
                                      child: Text(
                                        tr('↩ zurück zu „{0}“', {'0': cardLabel(store, b, back)}),
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: green),
                                      ),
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
          tr('Spalten = Abschnitte von links nach rechts, bei Pfeilen zwischen Abschnitten in Pfeilrichtung. Spuren = oben markierte Tags und Abzweig-Boards. Klick auf eine Karte zeigt sie im Board.'),
          style: TextStyle(fontSize: 12, color: p.muted),
        ),
      ],
    );
  }
}

Color _groupBorder(Board b, BoardCard c, Palette p) {
  final g = b.groupAt(c);
  return g == null ? p.line : p.category(g.color);
}

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.card, required this.border, required this.selected, required this.onTap, this.label});
  final BoardCard card;

  /// Fester Titel (Karten aus einem anderen Board).
  final String? label;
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
    final title = label ??
        (note
            ? card.text.trim().replaceAll('\n', ' ')
            : (e == null || e.deleted ? tr('Idee wurde gelöscht') : (e.title.isEmpty ? tr('Ohne Titel') : e.title)));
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

        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                note ? tr('Notiz') : (cat?.name ?? tr('Idee')),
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


/// Kurzer Name einer Karte (Titel der Idee, erste Zeile der Notiz, Ziel einer Sprungkarte).
String cardLabel(AppStore store, Board b, BoardCard c) {
  switch (c.kind) {
    case CardKind.note:
      final t = c.text.trim().split('\n').first;
      return t.isEmpty ? tr('Notiz') : t;
    case CardKind.idea:
      final e = c.entryId == null ? null : store.entry(c.entryId!);
      if (e == null || e.deleted) return tr('Gelöschte Idee');
      return e.title.isEmpty ? tr('Ohne Titel') : e.title;
    case CardKind.branch:
      return tr('Abzweig: {0}', {'0': store.board(c.targetBoardId ?? '')?.name ?? tr('gelöschtes Board')});
    case CardKind.entry:
      return tr('Einstieg');
    case CardKind.back:
      return tr('Rückkehr');
  }
}

/// Wohin die Sprungkarte führt, als Text („Board › Karte“).
String jumpTargetLabel(AppStore store, BoardCard c) {
  final tb = c.targetBoardId == null ? null : store.board(c.targetBoardId!);
  if (tb == null) return tr('Board gibt es nicht mehr');
  final tc = c.targetCardId == null ? null : tb.card(c.targetCardId!);
  return tc == null ? tb.name : '${tb.name} › ${cardLabel(store, tb, tc)}';
}

class _BranchChoice {
  _BranchChoice({this.boardId, this.name});
  final String? boardId;
  final String? name;
}

class _BranchDialog extends StatefulWidget {
  const _BranchDialog({required this.board, required this.suggestion});
  final Board board;
  final String suggestion;

  @override
  State<_BranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends State<_BranchDialog> {
  late final name = TextEditingController(text: widget.suggestion);
  bool existing = false;
  String? boardId;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final others = store.boards.where((x) => x.id != widget.board.id).toList();
    return AlertDialog(
      title: Text(tr('Abzweig anlegen')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Ein Abzweig führt in ein eigenes Board, z. B. für eine optionale Route. Mit „Rückkehr“ legst du fest, wo es zurückgeht.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, label: Text(tr('Neues Board'))),
                ButtonSegment(value: true, label: Text(tr('Bestehendes Board'))),
              ],
              selected: {existing},
              onSelectionChanged: others.isEmpty ? null : (v) => setState(() => existing = v.first),
            ),
            const SizedBox(height: 12),
            if (!existing)
              TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Name des neuen Boards')))
            else
              DropdownButtonFormField<String>(
                initialValue: boardId,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Board')),
                items: [for (final x in others) DropdownMenuItem(value: x.id, child: Text(x.name))],
                onChanged: (v) => setState(() => boardId = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton(
          onPressed: existing && boardId == null
              ? null
              : () => Navigator.pop(
                    context,
                    existing ? _BranchChoice(boardId: boardId) : _BranchChoice(name: name.text.trim().isEmpty ? widget.suggestion : name.text.trim()),
                  ),
          child: Text(tr('Anlegen')),
        ),
      ],
    );
  }
}

/// Wählt Board und Karte, zu der ein Rückkehr-Punkt führt.
class _ReturnDialog extends StatefulWidget {
  const _ReturnDialog({required this.board, this.preferBoard});
  final Board board;
  final String? preferBoard;

  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends State<_ReturnDialog> {
  String? boardId;
  String q = '';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final others = store.boards.where((x) => x.id != widget.board.id).toList();
    boardId ??= others.any((x) => x.id == widget.preferBoard) ? widget.preferBoard : others.firstOrNull?.id;
    final target = boardId == null ? null : store.board(boardId!);
    final cards = [
      if (target != null)
        for (final c in [...target.cards]..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y)))
          if (!c.isJump && (q.isEmpty || cardLabel(store, target, c).toLowerCase().contains(q.toLowerCase()))) c,
    ];
    return AlertDialog(
      title: Text(tr('Rückkehr-Punkt anlegen')),
      content: SizedBox(
        width: 440,
        height: 440,
        child: others.isEmpty
            ? Text(tr('Es gibt noch kein anderes Board.'), style: TextStyle(color: p.muted))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: boardId,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Zurück in das Board')),
                    items: [for (final x in others) DropdownMenuItem(value: x.id, child: Text(x.name))],
                    onChanged: (v) => setState(() => boardId = v),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: tr('Karte suchen …'), isDense: true),
                    onChanged: (v) => setState(() => q = v.trim()),
                  ),
                  const SizedBox(height: 6),
                  Text(tr('An welcher Karte geht es weiter?'), style: TextStyle(fontSize: 13, color: p.muted)),
                  Expanded(
                    child: cards.isEmpty
                        ? Center(child: Text(tr('Keine Karten in diesem Board.'), style: TextStyle(color: p.muted)))
                        : ListView(
                            children: [
                              for (final c in cards)
                                ListTile(
                                  dense: true,
                                  leading: Icon(c.kind == CardKind.note ? Icons.sticky_note_2_outlined : Icons.lightbulb_outline,
                                      size: 20, color: p.muted),
                                  title: Text(cardLabel(store, target!, c), overflow: TextOverflow.ellipsis),
                                  subtitle: target.groupAt(c) == null ? null : Text(target.groupAt(c)!.title),
                                  onTap: () => Navigator.pop(context, (target.id, c.id)),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen')))],
    );
  }
}

/// Größte Schriftgröße zwischen [min] und [max], bei der [text] in [box] passt, ohne dass ein Wort
/// getrennt werden muss (das längste Wort passt in eine Zeile).
double fitTitleSize(String text, Size box, TextStyle style,
    {required double max, required double min, TextScaler scaler = TextScaler.noScaling}) {
  if (box.width <= 0 || box.height <= 0) return min;
  final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  double widthOf(String t, double fs) {
    final tp = TextPainter(
      text: TextSpan(text: t, style: style.copyWith(fontSize: fs)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  var fs = max;
  // Längstes Wort muss in eine Zeile passen.
  final w1 = words.isEmpty ? widthOf(text, fs) : words.map((w) => widthOf(w, fs)).reduce(math.max);
  if (w1 > box.width) fs = fs * box.width / w1 * .95;
  while (fs > min) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style.copyWith(fontSize: fs)),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      textScaler: scaler,
    )..layout(maxWidth: box.width);
    final fits = tp.height <= box.height;
    tp.dispose();
    if (fits) break;
    fs *= .9;
  }
  return fs.clamp(min, max);
}


/// Knöpfe zu Beziehungsnetz, Welt-Zeitleiste und Landkarten (früher in der Seitenleiste).
class WorldViewButtons extends StatelessWidget {
  const WorldViewButtons({super.key, required this.onSection});
  final ValueChanged<Section> onSection;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget b(Section s, IconData icon, String label) => IconButton.outlined(
          tooltip: label,
          onPressed: () => onSection(s),
          icon: Icon(icon),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 1, height: 28, color: p.line, margin: const EdgeInsets.only(right: 8)),
        b(Section.relations, Icons.hub_outlined, tr('Beziehungsnetz')),
        const SizedBox(width: 6),
        b(Section.timeline, Icons.timeline_outlined, tr('Welt-Zeitleiste')),
        const SizedBox(width: 6),
        b(Section.maps, Icons.map_outlined, tr('Landkarten')),
      ],
    );
  }
}
