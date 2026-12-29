import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../worldbuilding.dart';
import 'map_art.dart';
import 'map_editor.dart';
import 'map_pins.dart';
import 'map_scene.dart';
import 'map_tools.dart';
import 'pan_zoom.dart';
import 'theme.dart';
import 'view_memory.dart';

/// Die Karte selbst: Ausschnitt, Zeichnen und Weitergabe von Maus, Fingern und Tasten an das Werkzeug.
/// Links bzw. ein Finger benutzt das Werkzeug; mittlere oder rechte Maustaste, Leertaste und zwei Finger
/// verschieben die Karte.
class MapStage extends StatefulWidget {
  const MapStage({super.key, required this.ed, required this.host, this.background});
  final MapEditor ed;
  final MapToolHost host;

  /// Eigenes Bild unter der Karte.
  final ImageProvider? background;

  @override
  State<MapStage> createState() => MapStageState();
}

class MapStageState extends State<MapStage> with PanZoom {
  MapEditor get ed => widget.ed;

  @override
  double get minZoom => .08;
  @override
  double get maxZoom => 14;

  late ToolHandler tool = ToolHandler.of(ed.tool, ed, widget.host);
  MapTool? _made;
  final ValueNotifier<ToolEvent?> _hover = ValueNotifier(null);
  final _Ground _ground = _Ground();
  String? _shown;
  bool _space = false;

  // Laufende Berührung
  bool _using = false, _panOnly = false, _secondary = false, _held = false;
  Timer? _longPress, _settle;
  DateTime _lastTap = DateTime(2000);
  Offset _lastTapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _made = ed.tool;
    ed.addListener(_edited);
    _loadBackground();
    unawaited(Future.wait([StampLibrary.load(), MapPaper.load()]).then((_) => ed.tick()));
  }

  @override
  void didUpdateWidget(MapStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ed != ed) {
      oldWidget.ed.removeListener(_edited);
      ed.addListener(_edited);
      _made = null;
      _edited();
      _shown = null;
    }
    if (oldWidget.ed != ed || oldWidget.background != widget.background) _loadBackground();
  }

  @override
  void dispose() {
    ed.removeListener(_edited);
    _stopImage();
    _longPress?.cancel();
    _settle?.cancel();
    _ground.dispose();
    _hover.dispose();
    super.dispose();
  }

  void _edited() {
    if (_made != ed.tool) {
      if (_using) tool.cancel();
      _using = false;
      _made = ed.tool;
      tool = ToolHandler.of(ed.tool, ed, widget.host);
      _hover.value = _hover.value;
    }
    if (mounted) setState(() {});
  }

  // ---- Bild unter der Karte ----

  ImageStream? _stream;
  late final ImageStreamListener _onImage = ImageStreamListener(
    (info, _) {
      final old = _image;
      _image = info;
      ed.scene.background = info.image;
      ed.size = Size(mapUnits, mapUnits * info.image.height / info.image.width);
      old?.dispose();
      if (mounted) setState(() {});
      ed.tick();
    },
    onError: (_, _) {
      // Nicht lesbar: leere Fläche im üblichen Format, Pins und Stempel bleiben benutzbar.
      ed.size = const Size(mapUnits, mapUnits * .75);
      if (mounted) setState(() {});
    },
  );
  ImageInfo? _image;

  void _stopImage() {
    _stream?.removeListener(_onImage);
    _stream = null;
    // Nur das eigene Bild wegnehmen: Beim Austausch des Bildes zeigt schon die neue Fläche ihres.
    if (_image == null || identical(ed.scene.background, _image!.image)) ed.scene.background = null;
    _image?.dispose();
    _image = null;
  }

  void _loadBackground() {
    _stopImage();
    final b = widget.background;
    if (b == null) {
      ed.size = ed.map.drawnSize;
    } else {
      ed.size = Size.zero;
      _stream = b.resolve(ImageConfiguration.empty)..addListener(_onImage);
    }
  }

  // ---- Ausschnitt ----

  /// Angefangene Linie oder angefangenes Reich fertigstellen.
  void finish() => tool.enter();

  void fit() => setState(() => fitRect((Offset.zero & ed.size).inflate(ed.size.longestSide * .012)));

  /// Handy: Die Karte füllt den Bildschirm, statt als schmaler Streifen in der Mitte zu liegen.
  void _cover() {
    zoom = math.max(view.width / ed.size.width, view.height / ed.size.height).clamp(minZoom, maxZoom);
    pan = view.center(Offset.zero) - ed.size.center(Offset.zero) * zoom;
  }

  /// [r] (Karten-Einheiten) in den oberen, freien Teil holen (Handy, Blatt ist offen).
  void reveal(Rect r, double freeHeight) {
    final at = MapView(pan, zoom).toScreen(r.center);
    if (at.dy > freeHeight - 40 || at.dy < 40 || at.dx < 30 || at.dx > view.width - 30) {
      setState(() => pan += Offset(view.width / 2, freeHeight / 2) - at);
    }
  }

  Offset get center => MapView(pan, zoom).toMap(view.center(Offset.zero));

  // ---- Maus und Finger ----

  ToolEvent _event(Offset local, PointerEvent ev) => ToolEvent(
    toWorld(local),
    ev.position,
    MapView(pan, zoom),
    touch: ev.kind == PointerDeviceKind.touch,
    shift: HardwareKeyboard.instance.isShiftPressed,
  );

  void _down(PointerDownEvent ev) {
    _longPress?.cancel();
    if (pointerDown(ev)) {
      // Zwei Finger: Zoomen statt Zeichnen, der angefangene Strich zählt nicht.
      if (_using) tool.cancel();
      _using = false;
      return;
    }
    final other = ev.buttons & (kSecondaryMouseButton | kMiddleMouseButton) != 0;
    _secondary = ev.buttons & kSecondaryMouseButton != 0;
    _panOnly = other || _space;
    _held = false;
    _using = false;
    if (_panOnly) return;
    if (ev.kind != PointerDeviceKind.touch && tool.brush) {
      _using = tool.start(_event(ev.localPosition, ev));
    } else if (ev.kind == PointerDeviceKind.touch && !tool.brush) {
      _longPress = Timer(const Duration(milliseconds: 550), () {
        if (!mounted || moved || pointers.length != 1) return;
        _held = true;
        HapticFeedback.selectionClick();
        tool.secondary(_event(ev.localPosition, ev));
      });
    }
  }

  void _move(PointerMoveEvent ev) {
    if (ev.kind != PointerDeviceKind.touch) _hover.value = _event(ev.localPosition, ev);
    if (_using && tool.brush && ev.kind != PointerDeviceKind.touch) {
      pointers[ev.pointer] = ev.localPosition;
      moved = true;
      tool.move(_event(ev.localPosition, ev));
      return;
    }
    final delta = pointerMove(
      ev,
      onStart: () {
        _longPress?.cancel();
        if (!_panOnly && !_held) _using = tool.start(_event(downAt!, ev));
      },
    );
    if (delta == null || _held) return;
    if (_using) {
      tool.move(_event(ev.localPosition, ev));
    } else {
      setState(() => pan += delta);
    }
  }

  void _up(PointerEvent ev) {
    _longPress?.cancel();
    final tap = pointerUp(ev);
    if (_using) {
      _using = false;
      ev is PointerCancelEvent ? tool.cancel() : tool.end();
      setState(() {});
      return;
    }
    if (!tap || _held || (_panOnly && !_secondary)) return;
    final e = _event(ev.localPosition, ev);
    if (_secondary) {
      tool.secondary(e);
      return;
    }
    final now = DateTime.now();
    final twice = now.difference(_lastTap).inMilliseconds < 350 && (ev.localPosition - _lastTapAt).distance < 16;
    _lastTap = twice ? DateTime(2000) : now;
    _lastTapAt = ev.localPosition;
    twice ? tool.doubleTap(e) : tool.tap(e);
  }

  // ---- Tasten ----

  /// Esc: angefangenes Zeichnen, dann die Auswahl aufheben. false = nichts davon.
  bool escape() {
    if (_using) {
      tool.cancel();
      _using = false;
      return true;
    }
    return tool.escape();
  }

  static final _tools = {
    LogicalKeyboardKey.digit1: MapTool.select,
    LogicalKeyboardKey.digit2: MapTool.land,
    LogicalKeyboardKey.digit3: MapTool.terrain,
    LogicalKeyboardKey.digit4: MapTool.line,
    LogicalKeyboardKey.digit5: MapTool.scatter,
    LogicalKeyboardKey.digit6: MapTool.stamp,
    LogicalKeyboardKey.digit7: MapTool.realm,
    LogicalKeyboardKey.digit8: MapTool.text,
    LogicalKeyboardKey.digit9: MapTool.pin,
  };

  KeyEventResult key(KeyEvent ev) {
    final k = ev.logicalKey, hw = HardwareKeyboard.instance;
    if (k == LogicalKeyboardKey.space && !typingInField()) {
      _space = ev is! KeyUpEvent;
      return KeyEventResult.handled;
    }
    if (ev is KeyUpEvent || typingInField()) return KeyEventResult.ignored;
    if (hw.isControlPressed || hw.isMetaPressed) {
      if (k == LogicalKeyboardKey.keyZ) {
        hw.isShiftPressed ? ed.redo() : ed.undo();
      } else if (k == LogicalKeyboardKey.keyY) {
        ed.redo();
      } else if (k == LogicalKeyboardKey.keyA) {
        ed.tool = MapTool.select;
        ed.selectAll();
      } else if (k == LogicalKeyboardKey.keyC) {
        ed.copy();
      } else if (k == LogicalKeyboardKey.keyX) {
        ed.copy();
        ed.deleteSelected();
      } else if (k == LogicalKeyboardKey.keyV) {
        ed.tool = MapTool.select;
        unawaited(ed.paste(at: _hover.value?.at));
      } else if (k == LogicalKeyboardKey.keyD) {
        ed.duplicate();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (hw.isAltPressed) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      if (ed.points.isNotEmpty) {
        ed.undo();
      } else if (tool case final SelectTool t) {
        t.delete();
      } else {
        ed.deleteSelected();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      return tool.enter() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.keyR && ed.sel.isNotEmpty) {
      ed.changeSelected((x) => x is MapStamp || x is MapText ? ed.rotated(x, ed.posOf(x), hw.isShiftPressed ? -90 : 90) : null);
      return KeyEventResult.handled;
    }
    final arrow = switch (k) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      _ => null,
    };
    if (arrow != null) {
      if (ed.sel.isEmpty) {
        setState(() => pan -= arrow * 80);
      } else {
        ed.nudge(arrow * (hw.isShiftPressed ? 20 : 2));
      }
      return KeyEventResult.handled;
    }
    final t = _tools[k];
    if (t != null) {
      ed.tool = t;
      return KeyEventResult.handled;
    }
    return panZoomKey(ev, fit);
  }

  // ---- Aufbau ----

  double _seenZoom = 0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    PinInfo.font = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    if (ed.size.isEmpty) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(
      builder: (context, box) {
        view = box.biggest;
        final seen = ViewMemory.of(ed.store).canvas, key = '${ed.map.id}|${ed.map.image ?? ''}';
        if (_shown != key) {
          _shown = key;
          // Beim ersten Mal alles zeigen, danach den Ausschnitt vom letzten Mal.
          if (seen[key] case final v?) {
            pan = v.pan;
            zoom = v.zoom;
          } else {
            view.width < 600 ? _cover() : fitRect((Offset.zero & ed.size).inflate(ed.size.longestSide * .012));
          }
        }
        seen[key] = (pan: pan, zoom: zoom);
        if (_seenZoom != zoom) {
          _seenZoom = zoom;
          // Während des Zoomens das vorhandene Bild strecken, danach scharf nachzeichnen.
          _ground.moving = true;
          _settle?.cancel();
          _settle = Timer(const Duration(milliseconds: 140), () {
            _ground.moving = false;
            ed.tick();
          });
        }
        final v = MapView(pan, zoom), dpr = MediaQuery.devicePixelRatioOf(context);
        return ClipRect(
          child: ValueListenableBuilder(
            valueListenable: _hover,
            builder: (context, hover, child) => MouseRegion(
              cursor: _space || _panOnly && pointers.isNotEmpty ? SystemMouseCursors.grab : tool.cursor(hover),
              onExit: (_) => _hover.value = null,
              child: child,
            ),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerHover: (e) {
                if (e.kind != PointerDeviceKind.touch) _hover.value = _event(e.localPosition, e);
              },
              onPointerSignal: pointerSignal,
              onPointerPanZoomStart: padStart,
              onPointerPanZoomUpdate: padUpdate,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(child: CustomPaint(painter: _MapPainter(ed, v, p, dpr, _ground))),
                  RepaintBoundary(
                    child: CustomPaint(painter: _ToolPainter(ed, tool, v, p.accent, _hover)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Der Untergrund als fertiges Bild in Bildschirm-Auflösung: Beim Verschieben und beim Arbeiten mit
/// Stempeln, Linien und Schrift muss die Küste mit ihren tausenden Punkten nicht jedes Mal neu gezeichnet werden.
class _Ground {
  ui.Image? _image;
  Object? _key;
  Rect _area = Rect.zero;
  double _scale = 0;
  bool moving = false;

  void dispose() {
    _image?.dispose();
    _image = null;
  }

  /// [c] zeichnet in Karten-Einheiten, [seen] ist der sichtbare Teil, [scale] Gerätepixel je Einheit.
  void paint(Canvas c, MapScene s, Rect seen, double scale, {required bool live}) {
    final key = s.groundKey, covers = _image != null && key == _key && _covers(seen);
    if (live || (moving && !covers)) return s.paintGround(c);
    if (!covers || (!moving && (scale / _scale - 1).abs() > .001)) _render(s, seen, scale, key);
    final img = _image!;
    c.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(_area.left, _area.top, img.width / _scale, img.height / _scale),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  bool _covers(Rect r) => _area.left <= r.left + .01 && _area.top <= r.top + .01 && _area.right >= r.right - .01 && _area.bottom >= r.bottom - .01;

  void _render(MapScene s, Rect seen, double scale, Object key) {
    // Etwas Rand, damit kleine Verschiebungen nichts kosten.
    final more = math.min(260 / scale, seen.longestSide * .2);
    final a = seen.inflate(more).intersect(Offset.zero & s.size);
    // Auf ganze Gerätepixel legen.
    double grid(double v) => (v * scale).floorToDouble() / scale;
    final left = grid(a.left), top = grid(a.top);
    final w = math.max(1, ((a.right - left) * scale).ceil()), h = math.max(1, ((a.bottom - top) * scale).ceil());
    final rec = ui.PictureRecorder(), c = Canvas(rec);
    c.scale(scale);
    c.translate(-left, -top);
    s.paintGround(c);
    final pic = rec.endRecording();
    _image?.dispose();
    _image = pic.toImageSync(w, h);
    pic.dispose();
    _key = key;
    _scale = scale;
    _area = Rect.fromLTRB(left, top, a.right, a.bottom);
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.ed, this.v, this.p, this.dpr, this.ground) : super(repaint: ed.canvas);
  final MapEditor ed;
  final MapView v;
  final Palette p;
  final double dpr;
  final _Ground ground;

  @override
  void paint(Canvas c, Size size) {
    ed.prepareScene();
    final s = ed.scene, sheet = Offset.zero & ed.size;
    final area = Rect.fromPoints(v.toMap(Offset.zero), v.toMap(size.bottomRight(Offset.zero)));
    final seen = area.intersect(sheet);
    if (seen.width <= 0 || seen.height <= 0) return;
    ui.Image? own(String f) => ed.images.file(ed.stampFile(f));
    c.save();
    c.translate(v.pan.dx, v.pan.dy);
    c.scale(v.zoom);
    c.save();
    c.clipRect(sheet);
    ground.paint(c, s, seen, v.zoom * dpr, live: ed.painting && (ed.tool == MapTool.land || ed.tool == MapTool.terrain));
    c.restore();
    final layers = ed.map.layers;
    for (final l in layers.order.reversed) {
      if (!layers.visible(l)) continue;
      c.save();
      if (l == MapLayer.pins) {
        c.scale(1 / v.zoom);
        paintPins(c, ed, p, scale: v.zoom, area: area.inflate(90 / v.zoom));
      } else {
        c.clipRect(sheet);
        s.paintLayer(c, l, seen, px: v.zoom * dpr, own: own);
      }
      c.restore();
    }
    c.restore();
  }

  /// Pins in gleichbleibender Größe. [c] zeichnet in Pixeln, [scale] Pixel je Karten-Einheit.
  static void paintPins(Canvas c, MapEditor ed, Palette p, {required double scale, required Rect area, double grow = 1, bool marks = true}) {
    for (final pin in ed.map.pins) {
      final at = ed.posOf(pin);
      if (!area.contains(at)) continue;
      c.save();
      c.translate(at.dx * scale, at.dy * scale);
      if (grow != 1) c.scale(grow);
      PinInfo.of(ed.store, pin, p.accent).paint(c, Offset.zero, p, ed.images, showName: pin.showName, selected: marks && ed.sel.contains(pin.id));
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => true;
}

/// Für den Export: dieselben Pins, fest an der Kartengröße ausgerichtet.
void paintMapPins(Canvas c, MapEditor ed, Palette p, {required double scale}) =>
    _MapPainter.paintPins(c, ed, p, scale: scale, area: (Offset.zero & ed.size).inflate(200), grow: scale * 1.35, marks: false);

class _ToolPainter extends CustomPainter {
  _ToolPainter(this.ed, this.tool, this.v, this.accent, this.hover) : super(repaint: Listenable.merge([ed.canvas, hover]));
  final MapEditor ed;
  final ToolHandler tool;
  final MapView v;
  final Color accent;
  final ValueNotifier<ToolEvent?> hover;

  @override
  void paint(Canvas c, Size size) {
    final snap = ed.tool == MapTool.stamp && ed.snapNew || ed.selected.any((x) => x is MapStamp && x.snap);
    if (snap) _grid(c, size);
    tool.paint(c, v, hover.value == null ? null : v.toMap(hover.value!.view.toScreen(hover.value!.at)), accent);
  }

  void _grid(Canvas c, Size size) {
    final cell = ed.cell * v.zoom;
    if (cell < 5) return;
    final sheet = Rect.fromPoints(v.toScreen(Offset.zero), v.toScreen(ed.size.bottomRight(Offset.zero))), seen = sheet.intersect(Offset.zero & size);
    final paint = Paint()
      ..color = accent.withValues(alpha: .35)
      ..strokeWidth = 1;
    for (var x = sheet.left; x <= seen.right + .5; x += cell) {
      if (x >= seen.left) c.drawLine(Offset(x, seen.top), Offset(x, seen.bottom), paint);
    }
    for (var y = sheet.top; y <= seen.bottom + .5; y += cell) {
      if (y >= seen.top) c.drawLine(Offset(seen.left, y), Offset(seen.right, y), paint);
    }
  }

  @override
  bool shouldRepaint(_ToolPainter old) => true;
}
