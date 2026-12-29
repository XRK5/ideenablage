import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../map_geometry.dart';
import '../worldbuilding.dart';
import 'map_editor.dart';
import 'map_pins.dart';
import 'map_scene.dart';
import 'map_text.dart';

/// Ausschnitt der Karte auf dem Bildschirm.
class MapView {
  const MapView(this.pan, this.zoom);
  final Offset pan;

  /// Pixel je Karten-Einheit.
  final double zoom;
  Offset toScreen(Offset u) => pan + u * zoom;
  Offset toMap(Offset s) => (s - pan) / zoom;
}

/// Eine Berührung oder ein Klick auf der Karte.
class ToolEvent {
  const ToolEvent(this.at, this.global, this.view, {this.touch = false, this.shift = false});

  /// Stelle in Karten-Einheiten.
  final Offset at;
  final Offset global;
  final MapView view;
  final bool touch, shift;
  double get px => view.zoom;

  /// Spielraum beim Treffen von Griffen, in Pixeln.
  double get reach => touch ? 24 : 11;
}

/// Was die Werkzeuge von der Seite brauchen: Fenster und Meldungen.
abstract interface class MapToolHost {
  void openPin(MapPin pin);
  void placePin(Offset at);
  void openRealm(MapRealm realm);

  /// Text eingeben; [fresh]: gerade erst gesetzt.
  void editText(MapText text, {required bool fresh});
  void menu(MapItem? item, Offset at, Offset global);
  void say(String text);

  /// Antippen markiert dazu statt neu (Knopf am Handy, am PC die Umschalttaste).
  bool get multi;

  /// Größe der Griffe, am Handy größer.
  double get handleRadius;
}

/// Die Bedienung eines Werkzeugs auf der Karte.
abstract class ToolHandler {
  ToolHandler(this.ed, this.host);
  final MapEditor ed;
  final MapToolHost host;

  factory ToolHandler.of(MapTool t, MapEditor ed, MapToolHost host) => switch (t) {
    MapTool.select => SelectTool(ed, host),
    MapTool.land => LandTool(ed, host),
    MapTool.terrain => TerrainTool(ed, host),
    MapTool.line => LineTool(ed, host),
    MapTool.scatter => ScatterTool(ed, host),
    MapTool.stamp => StampTool(ed, host),
    MapTool.realm => RealmTool(ed, host),
    MapTool.text => TextTool(ed, host),
    MapTool.pin => PinTool(ed, host),
  };

  /// Pinsel: malt schon beim Drücken der Maustaste.
  bool get brush => false;

  /// Beginn des Ziehens. false = die Karte wird verschoben.
  bool start(ToolEvent e) => false;
  void move(ToolEvent e) {}
  void end() {}

  /// Zweiter Finger oder Esc mitten im Ziehen.
  void cancel() {}
  void tap(ToolEvent e) {}
  void doubleTap(ToolEvent e) => tap(e);

  /// Rechtsklick bzw. langes Drücken.
  void secondary(ToolEvent e) {
    final x = ed.hit(e.at, px: e.px);
    if (x != null && !ed.sel.contains(x.id)) ed.select([x.id]);
    host.menu(x, e.at, e.global);
  }

  /// true = es gab etwas abzubrechen.
  bool escape() {
    if (ed.sel.isEmpty) return false;
    ed.select(const []);
    return true;
  }

  bool enter() => false;
  MouseCursor cursor(ToolEvent? hover) => SystemMouseCursors.precise;

  /// Auf die Karte gezeichnete Hilfen. [c] zeichnet in Bildschirm-Pixeln.
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {}

  bool free(MapLayer l, String name) {
    if (ed.editable(l)) return true;
    host.say(ed.map.layers.visible(l) ? tr('Die Ebene „{0}“ ist gesperrt.', {'0': name}) : tr('Die Ebene „{0}“ ist ausgeblendet.', {'0': name}));
    return false;
  }

  // ---- Zeichenhilfen ----

  /// Größe der Griffe: kleiner, wenn die Punkte auf dem Bildschirm eng beieinander liegen.
  static double fit(List<Offset> ps, MapView v, double r) {
    var near = double.infinity;
    for (var i = 1; i < ps.length; i++) {
      near = math.min(near, (ps[i] - ps[i - 1]).distance);
    }
    return (near * v.zoom * .3).clamp(3.5, r);
  }

  static void handle(Canvas c, Offset at, Color accent, {double r = 5, bool full = false}) {
    c.drawCircle(at, r + 1.2, Paint()..color = accent);
    c.drawCircle(at, r - 1.2, Paint()..color = full ? accent : Colors.white);
  }

  static Paint line(Color color, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..strokeWidth = width
    ..color = color;

  /// Kreis des Pinsels mit dunklem Schildchen, was er gerade tut.
  static void brushCursor(Canvas c, Offset at, double r, String label, Color accent) {
    c.drawCircle(at, r, Paint()..color = accent.withValues(alpha: .16));
    c.drawCircle(at, r, line(Colors.white, 4));
    c.drawCircle(at, r, line(accent, 2));
    chip(c, at + Offset(r * .75, r * .8), label);
  }

  static void chip(Canvas c, Offset at, String label) {
    if (label.isEmpty) return;
    final t = TextPainter(
      text: TextSpan(text: label, style: TextStyle(fontFamily: PinInfo.font.fontFamily, fontFamilyFallback: PinInfo.font.fontFamilyFallback, fontSize: 12, height: 1.33, color: Colors.white)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 220);
    c.drawRRect(RRect.fromRectAndRadius(at & Size(t.width + 16, t.height + 8), const Radius.circular(6)), Paint()..color = const Color(0xFF1C1B22));
    t.paint(c, at + const Offset(8, 4));
    t.dispose();
  }
}

enum _Grip { corner, rotate, point, between, textEnd, textBend, body, legend, bar }

/// Auswählen und die Griffe am Markierten. Linie, Reich, Schrift und Pin bauen darauf auf.
class SelectTool extends ToolHandler {
  SelectTool(super.ed, super.host);

  (_Grip, int)? _grab;
  Offset _from = Offset.zero;
  bool _changed = false;
  List<MapItem> _old = const [];
  List<Offset> _frame = const [];
  Offset? _legendAt;

  /// Aufgezogener Rahmen zum Markieren.
  Rect? _marquee;
  Set<String> _before = const {};

  /// Punkt, der zuletzt angefasst wurde (Entf entfernt ihn).
  int? point;

  /// Ecken des Rahmens um das Markierte: links oben, rechts oben, rechts unten, links unten.
  List<Offset> frame() {
    final all = ed.selected;
    if (all.isEmpty || (all.length == 1 && all.single is! MapStamp)) return const [];
    if (ed.one case MapStamp s) {
      final r = MapEditor.drawnBox(s).inflate(3), m = ed.posOf(s), a = s.degrees * math.pi / 180;
      Offset at(double x, double y) {
        final u = s.flip ? -x : x;
        return m + Offset(u * math.cos(a) - y * math.sin(a), u * math.sin(a) + y * math.cos(a));
      }

      final ps = [at(r.left, r.top), at(r.right, r.top), at(r.right, r.bottom), at(r.left, r.bottom)];
      return s.flip ? [ps[1], ps[0], ps[3], ps[2]] : ps;
    }
    var box = ed.boundsOfItem(all.first);
    for (final x in all.skip(1)) {
      box = box.expandToInclude(ed.boundsOfItem(x));
    }
    return [box.topLeft, box.topRight, box.bottomRight, box.bottomLeft];
  }

  static Offset _knob(List<Offset> f, MapView v) {
    final a = v.toScreen(f[0]), b = v.toScreen(f[1]), d = v.toScreen(f[3]);
    final up = a - d, len = math.max(1.0, up.distance);
    return (a + b) / 2 + up / len * 24;
  }

  static List<Offset> _pointsOf(MapItem? x) => switch (x) {
    MapLine l => l.points,
    MapRealm r => r.points,
    _ => const [],
  };

  /// Stellen zwischen zwei Punkten, an denen sich ein neuer einfügen lässt.
  static List<Offset> _between(MapItem x, MapView v) {
    final ps = _pointsOf(x), closed = x is MapRealm;
    final curve = switch (x) {
      MapLine l => LineArt.of(l).center,
      MapRealm r => RealmArt.of(r).outline,
      _ => const <Offset>[],
    };
    return [
      for (var i = 0; i < ps.length - (closed ? 0 : 1); i++)
        if ((ps[i] + ps[(i + 1) % ps.length]) / 2 case final mid)
          (v.toScreen(ps[i]) - v.toScreen(ps[(i + 1) % ps.length])).distance < 56 ? Offset.infinite : _nearest(curve, mid),
    ];
  }

  static Offset _nearest(List<Offset> curve, Offset p) {
    var best = p, d = double.infinity;
    for (final q in curve) {
      final x = (q - p).distanceSquared;
      if (x < d) (best, d) = (q, x);
    }
    return best;
  }

  (_Grip, int)? gripAt(ToolEvent e) {
    final x = ed.one, s = e.view.toScreen(e.at);
    bool near(Offset u) => u.isFinite && (e.view.toScreen(u) - s).distance <= e.reach;
    if (x != null && !ed.editable(MapEditor.layerOf(x))) return null;
    if (x is MapLine || x is MapRealm) {
      final ps = _pointsOf(x);
      for (var i = ps.length - 1; i >= 0; i--) {
        if (near(ps[i])) return (_Grip.point, i);
      }
      final mid = _between(x!, e.view);
      for (var i = 0; i < mid.length; i++) {
        if (near(mid[i])) return (_Grip.between, i);
      }
      return null;
    }
    if (x is MapText) {
      final (a, m, b) = textGrips(x);
      if (near(m)) return (_Grip.textBend, 0);
      if (near(a)) return (_Grip.textEnd, 0);
      if (near(b)) return (_Grip.textEnd, 1);
      return null;
    }
    final f = frame();
    if (f.isEmpty) return null;
    if ((_knob(f, e.view) - s).distance <= e.reach) return (_Grip.rotate, 0);
    for (var i = 0; i < 4; i++) {
      if (near(f[i])) return (_Grip.corner, i);
    }
    return null;
  }

  (Offset, Offset, Offset) textGrips(MapText t) {
    final a = ed.scene.textArt(t), below = t.size * .28;
    Offset at(double s) => a.toMap(a.at(s, below: below).$1);
    return (at(-a.length / 2), at(0), at(a.length / 2));
  }

  @override
  bool start(ToolEvent e) {
    _from = e.at;
    _changed = false;
    point = null;
    final g = gripAt(e);
    if (g != null) {
      _grab = g;
      _old = ed.selected;
      _frame = frame();
      if (g.$1 == _Grip.point) point = g.$2;
      if (g.$1 == _Grip.between) {
        // Neuer Punkt, der sofort mitgezogen wird.
        final at = _between(ed.one!, e.view)[g.$2];
        _touch();
        ed.put(_withPoints(ed.one!, [..._pointsOf(ed.one)]..insert(g.$2 + 1, at)));
        _old = ed.selected;
        _grab = (_Grip.point, point = g.$2 + 1);
      }
      return true;
    }
    return _startBody(e);
  }

  bool _startBody(ToolEvent e) {
    final x = ed.hit(e.at, px: e.px, realms: false, slack: e.touch ? 10 : 5, only: movable);
    final adding = e.shift || host.multi;
    if (x != null && (!e.touch || ed.sel.contains(x.id) || x is MapPin)) {
      if (!ed.sel.contains(x.id)) adding ? ed.toggle(x.id) : ed.select([x.id]);
      _grab = (_Grip.body, 0);
      _old = ed.selected;
      return true;
    }
    final l = _legendHit(e.at);
    if (l != null && (!e.touch || ed.sel.isEmpty)) {
      _grab = (l ? _Grip.legend : _Grip.bar, 0);
      final a = ed.scene.legendArt!;
      _legendAt = (l ? a.box : a.bar)!.topLeft;
      return true;
    }
    if (adding && movable == null) {
      _before = {...ed.sel};
      _marquee = Rect.fromPoints(e.at, e.at);
      return true;
    }
    return false;
  }

  /// Welche Ebenen sich mit diesem Werkzeug verschieben lassen (null = alle).
  Set<MapLayer>? get movable => null;

  /// true = Legende, false = Maßstab.
  bool? _legendHit(Offset at) {
    if (movable != null || !ed.editable(MapLayer.legend)) return null;
    final a = ed.scene.legendArt;
    if (a?.box?.contains(at) ?? false) return true;
    return (a?.bar?.inflate(6).contains(at) ?? false) ? false : null;
  }

  static MapItem _withPoints(MapItem x, List<Offset> ps) => switch (x) {
    MapLine l => l.clone()..points = ps,
    MapRealm r => r.clone()..points = ps,
    _ => x,
  };

  void _touch() {
    if (!_changed) ed.remember();
    _changed = true;
  }

  @override
  void move(ToolEvent e) {
    if (_marquee != null) {
      _marquee = Rect.fromPoints(_from, e.at);
      ed.sel
        ..clear()
        ..addAll(_before);
      for (final x in <MapItem>[...ed.map.stamps, ...ed.map.texts, ...ed.map.lines, ...ed.map.pins]) {
        if (ed.editable(MapEditor.layerOf(x)) && _marquee!.overlaps(ed.boundsOfItem(x))) ed.sel.add(x.id);
      }
      ed.tick();
      return;
    }
    final (g, i) = _grab!;
    _touch();
    final d = e.at - _from;
    switch (g) {
      case _Grip.body:
        for (final x in _old) {
          final y = ed.moved(x, d);
          ed.put(y is MapStamp && y.snap ? ed.snapped(y) : y);
        }
        ed.tick();
        return;
      case _Grip.legend || _Grip.bar:
        final l = ed.map.legend!, at = _legendAt! + d;
        ed.map.legend = g == _Grip.legend ? l.copyWith(box: at) : l.copyWith(bar: at);
        ed.tick();
        return;
      case _Grip.corner:
        final anchor = _frame[(i + 2) % 4], diag = _frame[i] - anchor, now = _frame[i] + d - anchor;
        final k = ((now.dx * diag.dx + now.dy * diag.dy) / diag.distanceSquared).clamp(.05, 40.0);
        for (final x in _old) {
          final y = ed.scaled(x, anchor, k);
          ed.put(y is MapStamp && y.snap ? ed.snapped(y) : y);
        }
      case _Grip.rotate:
        final c = (_frame[0] + _frame[2]) / 2;
        final knob = e.view.toMap(_knob(_frame, e.view));
        var deg = ((e.at - c).direction - (knob - c).direction) * 180 / math.pi;
        final base = _old.length == 1 && _old.single is MapStamp ? (_old.single as MapStamp).degrees : 0.0;
        final whole = base + deg, step = e.shift ? 15.0 : 45.0, snap = (whole / step).round() * step;
        if (e.shift || (whole - snap).abs() < 3) deg = snap - base;
        for (final x in _old) {
          ed.put(ed.rotated(x, c, deg));
        }
      case _Grip.point:
        movePoint(_old.single, i, _pointsOf(_old.single)[i] + d, e);
      case _Grip.textEnd:
        _dragEnd(_old.single as MapText, i, e.at);
      case _Grip.textBend:
        _dragBend(_old.single as MapText, e.at);
      case _Grip.between:
        break;
    }
    ed.notify();
  }

  void movePoint(MapItem x, int i, Offset to, ToolEvent e) => ed.put(_withPoints(x, [..._pointsOf(x)]..[i] = to));

  /// Ende der Schrift ziehen: dreht sie um das andere Ende und zieht sie auseinander.
  void _dragEnd(MapText t, int end, Offset to) {
    final (a, _, b) = textGrips(t);
    final fix = end == 0 ? b : a, old = (end == 0 ? a : b) - fix, now = to - fix;
    if (now.distance < 8) return;
    final n = math.max(1, t.text.characters.length - 1), art = ed.scene.textArt(t);
    final wide = art.length * now.distance / math.max(1, old.distance);
    final spacing = (t.spacing + (wide - art.length) / n).clamp(-t.size * .12, 300).toDouble();
    final turn = (now.direction - old.direction) * 180 / math.pi;
    final next = t.clone()
      ..spacing = spacing
      ..angle = (t.angle + turn + 180) % 360 - 180;
    if (next.angle.abs() < 2) next.angle = 0;
    // Verschieben, bis das andere Ende wieder dort liegt, wo es war.
    final layout = MapTextArt.layout(next, ink: Colors.black, halo: Colors.white), below = t.size * .28;
    final at = layout.toMap(layout.at(end == 0 ? layout.length / 2 : -layout.length / 2, below: below).$1);
    layout.dispose();
    next
      ..x = next.x + fix.dx - at.dx
      ..y = next.y + fix.dy - at.dy;
    ed.put(next);
  }

  /// Mitte ziehen: Pfeilhöhe des Bogens zwischen den Enden.
  void _dragBend(MapText t, Offset to) {
    final (a, m, b) = textGrips(t);
    final chord = b - a, len = math.max(1.0, chord.distance), up = Offset(chord.dy, -chord.dx) / len;
    final h = (to.dx - a.dx) * up.dx + (to.dy - a.dy) * up.dy;
    // Bogenwinkel aus Sehne und Höhe.
    var bend = 4 * math.atan(2 * h / len) * 180 / math.pi;
    if (bend.abs() < 5) bend = 0;
    final next = t.clone()..bend = bend.clamp(-240, 240).toDouble();
    final layout = MapTextArt.layout(next, ink: Colors.black, halo: Colors.white);
    final mid = layout.toMap(layout.at(0, below: t.size * .28).$1), want = (a + b) / 2 + up * h;
    layout.dispose();
    ed.put(
      next
        ..x = next.x + want.dx - mid.dx
        ..y = next.y + want.dy - mid.dy,
    );
    assert(m.isFinite);
  }

  @override
  void end() {
    _grab = null;
    _marquee = null;
    _old = const [];
    ed.notify();
  }

  @override
  void cancel() {
    _grab = null;
    _marquee = null;
    if (_changed) ed.revert();
    _changed = false;
  }

  @override
  void tap(ToolEvent e) {
    final g = gripAt(e);
    if (g?.$1 == _Grip.point) {
      point = g!.$2;
      ed.tick();
      return;
    }
    point = null;
    final x = ed.hit(e.at, px: e.px, slack: e.touch ? 10 : 5);
    if (x == null || _legendHit(e.at) != null) {
      if (!(e.shift || host.multi) && ed.sel.isNotEmpty) ed.select(const []);
    } else if (e.shift || host.multi) {
      ed.toggle(x.id);
    } else if (x is MapPin) {
      host.openPin(x);
    } else if (x is MapRealm && ed.one?.id == x.id && x.entryId != null) {
      host.openRealm(x);
    } else {
      ed.select([x.id]);
    }
  }

  @override
  void doubleTap(ToolEvent e) {
    final x = ed.one;
    if (x is MapText && ed.scene.textArt(x).hit(e.at, 4 / e.px)) {
      host.editText(x, fresh: false);
    } else {
      tap(e);
    }
  }

  /// Entf: erst der angefasste Punkt, sonst alles Markierte.
  void delete() {
    final x = ed.one, i = point, ps = _pointsOf(x);
    if (i != null && x != null && i < ps.length && ps.length > (x is MapRealm ? 3 : 2)) {
      point = null;
      ed.edit(() => ed.put(_withPoints(x, [...ps]..removeAt(i))));
    } else {
      ed.deleteSelected();
    }
  }

  @override
  MouseCursor cursor(ToolEvent? hover) {
    if (_grab != null) return SystemMouseCursors.grabbing;
    if (hover == null) return MouseCursor.defer;
    if (gripAt(hover) != null) return SystemMouseCursors.click;
    final x = ed.hit(hover.at, px: hover.px, realms: false, only: movable);
    return x == null && _legendHit(hover.at) == null ? idleCursor : SystemMouseCursors.move;
  }

  MouseCursor get idleCursor => MouseCursor.defer;

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    final r = host.handleRadius;
    final all = ed.selected, x = ed.one;
    if (x is MapLine || x is MapRealm) {
      final curve = x is MapLine ? LineArt.of(x).center : RealmArt.of(x as MapRealm).outline;
      final path = Path()..addPolygon([for (final p in curve) v.toScreen(p)], x is MapRealm);
      c.drawPath(path, ToolHandler.line(accent, 2));
      for (final m in _between(x!, v)) {
        if (m.isFinite) ToolHandler.handle(c, v.toScreen(m), accent.withValues(alpha: .55), r: ToolHandler.fit(_pointsOf(x), v, r) * .6);
      }
      final ps = _pointsOf(x), near = ToolHandler.fit(ps, v, r);
      for (var i = 0; i < ps.length; i++) {
        ToolHandler.handle(c, v.toScreen(ps[i]), accent, r: near, full: i == point);
      }
    } else if (x is MapText) {
      final a = ed.scene.textArt(x);
      c.drawPath(Path()..addPolygon([for (final p in a.curve(below: x.size * .28)) v.toScreen(p)], false), ToolHandler.line(accent, 2));
      final (s, m, e) = textGrips(x);
      for (final p in [s, m, e]) {
        ToolHandler.handle(c, v.toScreen(p), accent, r: r);
      }
    } else {
      final f = frame();
      if (f.isNotEmpty) {
        final box = [for (final p in f) v.toScreen(p)];
        if (all.length > 1) {
          for (final x in all) {
            if (x is MapPin) continue;
            final b = ed.boundsOfItem(x);
            c.drawRect(Rect.fromPoints(v.toScreen(b.topLeft), v.toScreen(b.bottomRight)), ToolHandler.line(accent.withValues(alpha: .5), 1));
          }
        }
        c.drawPath(Path()..addPolygon(box, true), ToolHandler.line(accent, 2));
        final knob = _knob(f, v);
        c.drawLine((box[0] + box[1]) / 2, knob, ToolHandler.line(accent, 2));
        ToolHandler.handle(c, knob, accent, r: r + 1);
        for (final p in box) {
          ToolHandler.handle(c, p, accent, r: r);
        }
      }
    }
    final m = _marquee;
    if (m != null) {
      final box = Rect.fromPoints(v.toScreen(m.topLeft), v.toScreen(m.bottomRight));
      c.drawRect(box, Paint()..color = accent.withValues(alpha: .12));
      c.drawRect(box, ToolHandler.line(accent, 1.5));
    }
  }
}

/// Linien und Reiche: Punkte antippen oder frei ziehen.
abstract class _DrawTool extends SelectTool {
  _DrawTool(super.ed, super.host);
  List<Offset>? _free;
  Offset? _last;

  MapLayer get layer;
  String get layerName;
  int get least;

  /// Fertige Punkte in ein neues Teil verwandeln.
  MapItem build(List<Offset> ps, String id);

  /// Rastet an vorhandenen Punkten ein.
  Offset snap(Offset at, ToolEvent e);

  @override
  Set<MapLayer>? get movable => {layer};

  @override
  bool start(ToolEvent e) {
    if (ed.points.isEmpty && gripAt(e) != null) return super.start(e);
    if (!free(layer, layerName)) return false;
    _free = [snap(e.at, e)];
    ed.tick();
    return true;
  }

  @override
  void move(ToolEvent e) {
    final f = _free;
    if (f == null) return super.move(e);
    if ((f.last - e.at).distance * e.px > 3) f.add(e.at);
    _last = e.at;
    _px = e.px;
    ed.tick();
  }

  double _px = 1;

  @override
  void end() {
    final f = _free;
    if (f == null) return super.end();
    _free = null;
    final drawn = simplifyLine(f, 2.2 / _px);
    if (ed.points.isEmpty) {
      _finish(drawn);
    } else {
      ed.points.addAll(drawn);
      ed.notify();
    }
  }

  @override
  void cancel() {
    if (_free == null) return super.cancel();
    _free = null;
    ed.tick();
  }

  @override
  void tap(ToolEvent e) {
    if (ed.points.isEmpty) {
      if (gripAt(e)?.$1 == _Grip.point) return super.tap(e);
      if (pick(e)) return;
      if (!free(layer, layerName)) return;
      ed.sel.clear();
    }
    ed.points.add(snap(e.at, e));
    _last = e.at;
    ed.notify();
  }

  /// Vorhandenes angetippt statt etwas Neues zu beginnen.
  bool pick(ToolEvent e) {
    final x = ed.hit(e.at, px: e.px, slack: e.touch ? 12 : 6, only: {layer});
    if (x == null) return false;
    ed.select([x.id]);
    return true;
  }

  @override
  void doubleTap(ToolEvent e) => ed.points.isEmpty ? tap(e) : enter();

  @override
  bool enter() {
    if (ed.points.isEmpty) return false;
    final ps = [...ed.points];
    ed.points.clear();
    _finish(ps);
    return true;
  }

  void _finish(List<Offset> ps) {
    if (ps.length < least) {
      ed.notify();
      return;
    }
    final id = ed.store.newId();
    ed.sel
      ..clear()
      ..add(id);
    ed.edit(() => ed.put(build(ps, id)));
  }

  @override
  bool escape() {
    if (ed.points.isEmpty) return super.escape();
    ed.points.clear();
    ed.notify();
    return true;
  }

  @override
  MouseCursor get idleCursor => SystemMouseCursors.precise;
  @override
  MouseCursor cursor(ToolEvent? hover) => hover != null && ed.points.isEmpty && gripAt(hover) != null ? SystemMouseCursors.click : SystemMouseCursors.precise;

  /// Punkte des Entwurfs samt Mauszeiger bzw. freiem Strich.
  List<Offset> draft(Offset? hover) => [...ed.points, ...?_free, if (_free == null && ed.points.isNotEmpty) ?hover];
}

class LineTool extends _DrawTool {
  LineTool(super.ed, super.host);
  @override
  MapLayer get layer => MapLayer.lines;
  @override
  String get layerName => tr('Flüsse und Wege');
  @override
  int get least => 2;

  @override
  MapLine build(List<Offset> ps, String id) {
    final s = ed.set;
    return MapLine(id: id, kind: s.line, points: ps, width: s.lineWidth, widen: s.line == LineKind.river && s.lineWiden, curved: s.lineCurved);
  }

  /// Enden anderer Linien, und Zuflüsse irgendwo auf einem Fluss.
  @override
  Offset snap(Offset at, ToolEvent e) {
    final reach = (e.touch ? 14 : 9) / e.px;
    Offset? best;
    var d = reach;
    for (final l in ed.map.lines) {
      for (final p in l.points) {
        if ((p - at).distance < d) (best, d) = (p, (p - at).distance);
      }
    }
    if (best != null) return best;
    for (final l in ed.map.lines) {
      if (l.kind != ed.set.line || l.kind == LineKind.border) continue;
      final near = SelectTool._nearest(LineArt.of(l).center, at);
      if ((near - at).distance < d) (best, d) = (near, (near - at).distance);
    }
    return best ?? at;
  }

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    final ps = draft(hover ?? _last);
    if (ps.length < 2) {
      super.paint(c, v, hover, accent);
      for (final p in ed.points) {
        ToolHandler.handle(c, v.toScreen(p), accent, r: host.handleRadius);
      }
      return;
    }
    final art = LineArt.of(build(ps, ''));
    c.save();
    c.translate(v.pan.dx, v.pan.dy);
    c.scale(v.zoom);
    ed.scene.paintLineList(c, [art]);
    c.restore();
    c.drawPath(Path()..addPolygon([for (final p in art.center) v.toScreen(p)], false), ToolHandler.line(accent, 2));
    for (final p in ed.points) {
      ToolHandler.handle(c, v.toScreen(p), accent, r: host.handleRadius);
    }
  }
}

class RealmTool extends _DrawTool {
  RealmTool(super.ed, super.host);
  @override
  MapLayer get layer => MapLayer.realms;
  @override
  String get layerName => tr('Reiche');
  @override
  int get least => 3;

  @override
  MapRealm build(List<Offset> ps, String id) {
    // Doppelter Schlusspunkt vom Antippen des Anfangs.
    final open = ps.length > 3 && (ps.first - ps.last).distance < 1 ? ps.sublist(0, ps.length - 1) : ps;
    return MapRealm(id: id, points: open, color: ed.freeRealmColor(), alpha: ed.set.realmAlpha, coast: ed.set.realmCoast);
  }

  @override
  Offset snap(Offset at, ToolEvent e) {
    var d = (e.touch ? 16 : 10) / e.px;
    var best = at;
    for (final r in ed.map.realms) {
      for (final p in r.points) {
        if ((p - at).distance < d) (best, d) = (p, (p - at).distance);
      }
    }
    return best;
  }

  @override
  bool pick(ToolEvent e) {
    final x = ed.realmAt(e.at);
    // Auf einem Grenzpunkt beginnt ein neues Reich, sonst ist das vorhandene gemeint.
    if (x == null || !ed.editable(layer) || snap(e.at, e) != e.at) return false;
    if (ed.one?.id == x.id) {
      host.openRealm(x);
    } else {
      ed.select([x.id]);
    }
    return true;
  }

  @override
  void tap(ToolEvent e) {
    final ps = ed.points;
    if (ps.length > 2 && (ps.first - e.at).distance * e.px <= e.reach) {
      enter();
    } else {
      super.tap(e);
    }
  }

  /// Gemeinsame Grenzpunkte der Nachbarn wandern mit.
  @override
  void movePoint(MapItem x, int i, Offset to, ToolEvent e) {
    final from = SelectTool._pointsOf(x)[i], at = snapPoint(x, to, e);
    super.movePoint(x, i, at, e);
    for (final r in _neighbours(x, from)) {
      ed.put(r.clone()..points = [for (final p in r.points) (p - from).distance < .6 ? at : p]);
    }
  }

  List<MapRealm>? _near;
  List<MapRealm> _neighbours(MapItem x, Offset from) => _near ??= [
    for (final r in ed.map.realms)
      if (r.id != x.id && r.points.any((p) => (p - from).distance < .6)) r,
  ];

  Offset snapPoint(MapItem x, Offset to, ToolEvent e) {
    var d = 10 / e.px;
    var best = to;
    final skip = {x.id, ...?_near?.map((r) => r.id)};
    for (final r in ed.map.realms) {
      if (skip.contains(r.id)) continue;
      for (final p in r.points) {
        if ((p - to).distance < d) (best, d) = (p, (p - to).distance);
      }
    }
    return best;
  }

  @override
  bool start(ToolEvent e) {
    _near = null;
    return super.start(e);
  }

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    final ps = draft(hover ?? _last);
    if (ps.length < 2) {
      super.paint(c, v, hover, accent);
    } else {
      final smooth = _free == null ? smoothLine(ps, closed: ps.length > 2) : ps;
      final path = Path()..addPolygon([for (final p in smooth) v.toScreen(p)], ps.length > 2);
      c.drawPath(path, Paint()..color = Color(ed.freeRealmColor()).withValues(alpha: .28));
      c.drawPath(path, ToolHandler.line(accent, 2));
    }
    for (final p in ed.points) {
      ToolHandler.handle(c, v.toScreen(p), accent, r: host.handleRadius);
    }
  }
}

class TextTool extends SelectTool {
  TextTool(super.ed, super.host);
  @override
  Set<MapLayer>? get movable => const {MapLayer.texts};
  @override
  MouseCursor get idleCursor => SystemMouseCursors.text;

  @override
  void tap(ToolEvent e) {
    if (gripAt(e) != null) return;
    final x = ed.hit(e.at, px: e.px, slack: 8, only: movable);
    if (x != null) {
      ed.select([x.id]);
      return;
    }
    ed.dropEmptyTexts();
    if (!free(MapLayer.texts, tr('Schrift'))) return;
    final t = ed.newText(e.at, '');
    ed.sel
      ..clear()
      ..add(t.id);
    ed.edit(() => ed.put(t));
    host.editText(t, fresh: true);
  }
}

class PinTool extends SelectTool {
  PinTool(super.ed, super.host);
  @override
  Set<MapLayer>? get movable => const {MapLayer.pins};
  @override
  MouseCursor get idleCursor => SystemMouseCursors.precise;

  @override
  void tap(ToolEvent e) {
    final x = ed.hit(e.at, px: e.px, slack: 6, only: movable);
    if (x != null) {
      ed.select([x.id]);
    } else if (_inside(ed, e.at) && free(MapLayer.pins, tr('Pins'))) {
      host.placePin(e.at);
    }
  }

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    super.paint(c, v, hover, accent);
    if (hover != null && _grab == null) ToolHandler.brushCursor(c, v.toScreen(hover), 10, tr('Pin setzen'), accent);
  }
}

bool _inside(MapEditor ed, Offset at) => at.dx >= 0 && at.dy >= 0 && at.dx <= ed.size.width && at.dy <= ed.size.height;

class StampTool extends SelectTool {
  StampTool(super.ed, super.host);
  @override
  Set<MapLayer>? get movable => const {MapLayer.stamps};
  @override
  MouseCursor get idleCursor => SystemMouseCursors.precise;

  @override
  void tap(ToolEvent e) {
    if (!_inside(ed, e.at) || !free(MapLayer.stamps, tr('Stempel'))) return;
    final s = stampAt(e.at);
    ed.sel.clear();
    ed.edit(() => ed.map.stamps.add(s));
  }

  /// Der nächste Stempel, wie er bei [at] aufgesetzt würde.
  MapStamp stampAt(Offset at) {
    final s = MapStamp(id: ed.store.newId(), asset: ed.set.stamp, x: at.dx / ed.size.width, y: at.dy / ed.size.height, size: ed.set.stampSize);
    return ed.snapNew ? ed.snapped(s) : s;
  }

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    super.paint(c, v, hover, accent);
    if (hover == null || _grab != null || !_inside(ed, hover)) return;
    final s = stampAt(hover), side = s.size * mapUnits * v.zoom;
    c.saveLayer(null, Paint()..color = const Color(0xB3FFFFFF));
    c.translate(v.pan.dx, v.pan.dy);
    c.scale(v.zoom);
    ed.scene.paintStamps(c, Offset.zero & ed.size, px: v.zoom, vector: true, only: [s], own: (f) => ed.images.file(ed.stampFile(f)));
    c.restore();
    ToolHandler.chip(c, v.toScreen(ed.posOf(s)) + Offset(side * .4, side * .42), MapEditor.stampName(s.asset));
  }
}

/// Gemeinsames der Pinsel: Strich von Stelle zu Stelle, Kreis unter der Maus.
abstract class _BrushTool extends ToolHandler {
  _BrushTool(super.ed, super.host);
  Offset _last = Offset.zero;
  MapContent? _before;

  @override
  bool get brush => true;
  double get radius;
  String get label;

  /// Vorbereiten; false = hier geht es nicht.
  bool begin();

  /// Von [a] nach [b] malen; true = etwas hat sich geändert.
  bool stroke(Offset a, Offset b);

  @override
  bool start(ToolEvent e) {
    final was = MapContent.of(ed.map);
    if (!begin()) return true;
    _before = was;
    ed.sel.clear();
    ed.painting = true;
    _last = e.at;
    _apply(e.at, e.at);
    return true;
  }

  void _apply(Offset a, Offset b) {
    if (stroke(a, b) && _before != null && !_noted) {
      ed.remember(before: _before);
      _noted = true;
    }
    ed.tick();
  }

  bool _noted = false;

  @override
  void move(ToolEvent e) {
    if (_before == null) return;
    _apply(_last, e.at);
    _last = e.at;
  }

  void _close() {
    _before = null;
    _noted = false;
    ed.painting = false;
  }

  @override
  void end() {
    if (_before == null) return;
    _close();
    ed.notify();
  }

  @override
  void cancel() {
    if (_before == null) return;
    final was = _before!, noted = _noted;
    _close();
    noted ? ed.revert() : was.applyTo(ed.map);
    ed.notify();
  }

  @override
  void tap(ToolEvent e) {
    if (start(e)) end();
  }

  @override
  MouseCursor cursor(ToolEvent? hover) => SystemMouseCursors.none;

  @override
  void paint(Canvas c, MapView v, Offset? hover, Color accent) {
    final at = _before != null ? _last : hover;
    if (at != null) ToolHandler.brushCursor(c, v.toScreen(at), radius * v.zoom, _before != null ? '' : label, accent);
  }
}

class LandTool extends _BrushTool {
  LandTool(super.ed, super.host);
  Uint8List _cells = Uint8List(0);
  int _cols = 0, _rows = 0;

  @override
  double get radius => ed.set.landBrush;
  @override
  String get label => ed.set.land ? tr('Land anfügen') : tr('Wasser malen');

  @override
  bool begin() {
    // Ohne Meer ist alles Land; auf einem eigenen Bild gibt es zuerst gar kein gemaltes Land.
    final now = ed.map.land ?? LandMask.filled(ed.size.height / ed.size.width, land: ed.map.image == null);
    _cols = now.grid.cols;
    _rows = now.grid.rows;
    _cells = Uint8List.fromList(now.grid.cells);
    return true;
  }

  @override
  bool stroke(Offset a, Offset b) {
    final r = MapEditor.paintLand(_cells, _cols, _rows, ed.size, a, b, radius, land: ed.set.land);
    if (r == null) return false;
    ed.landDirty = ed.map.land == null ? null : ed.landDirty?.union(r) ?? r;
    ed.map.land = LandMask(PackedGrid(_cols, _rows, _cells));
    return true;
  }
}

class TerrainTool extends _BrushTool {
  TerrainTool(super.ed, super.host);
  final Map<Terrain, Uint8List> _layers = {};
  int _cols = 0, _rows = 0;

  @override
  double get radius => ed.set.terrainBrush;
  @override
  String get label => ed.set.terrain == null ? tr('Radierer') : terrainName(ed.set.terrain!);

  @override
  bool begin() {
    final now = ed.map.terrain ?? TerrainGrid.empty(ed.size.height / ed.size.width);
    _cols = now.cols;
    _rows = now.rows;
    _layers
      ..clear()
      ..addAll({for (final e in now.layers.entries) e.key: Uint8List.fromList(e.value.cells)});
    return true;
  }

  @override
  bool stroke(Offset a, Offset b) {
    final s = ed.set, t = s.terrain;
    final r = MapEditor.paintTerrain(_layers, _cols, _rows, ed.size, a, b, radius, t, s.terrainSoft);
    var any = false;
    if (r != null) {
      ed.terrainDirty = ed.map.terrain == null ? null : ed.terrainDirty?.union(r) ?? r;
      ed.map.terrain = TerrainGrid(_cols, _rows, {for (final e in _layers.entries) e.key: PackedGrid(_cols, _rows, e.value, bits: 4)});
      any = true;
    }
    if (!s.terrainStamps || !ed.editable(MapLayer.stamps)) return any;
    if (t == null) {
      const mine = [ScatterSet.pines, ScatterSet.trees, ScatterSet.cacti, ScatterSet.mountains];
      return ed.eraseStampsAt(b, radius * .9, only: {for (final x in mine) ...x.stamps}) || any;
    }
    final set = ScatterSet.forTerrain(t), cells = _layers[t];
    if (set == null || cells == null) return any;
    final d = switch (t) {
      Terrain.forest => .72,
      Terrain.rock => .55,
      _ => 0.0,
    };
    final k = t == Terrain.forest || t == Terrain.rock ? 1.0 : .5;
    bool inside(Offset q) =>
        (k == 1 || ed.chance(.12)) &&
        cells[(q.dy / ed.size.height * _rows).floor().clamp(0, _rows - 1) * _cols + (q.dx / ed.size.width * _cols).floor().clamp(0, _cols - 1)] > 9;
    return ed.scatterAt(b, radius * .85, set, density: d, mix: .22, ok: inside) || any;
  }
}

class ScatterTool extends _BrushTool {
  ScatterTool(super.ed, super.host);
  @override
  double get radius => ed.set.scatterBrush;
  @override
  String get label => ed.set.scatterErase ? tr('Stempel entfernen') : scatterName(ed.set.scatter);
  @override
  bool begin() => free(MapLayer.stamps, tr('Stempel'));

  @override
  bool stroke(Offset a, Offset b) {
    final s = ed.set;
    if (s.scatterErase) return ed.eraseStampsAt(b, radius);
    return ed.scatterAt(b, radius, s.scatter, density: s.density, mix: s.mix);
  }
}

String terrainName(Terrain t) => switch (t) {
  Terrain.forest => tr('Wald'),
  Terrain.grass => tr('Gras'),
  Terrain.desert => tr('Wüste'),
  Terrain.snow => tr('Schnee'),
  Terrain.swamp => tr('Sumpf'),
  Terrain.rock => tr('Fels'),
};

String scatterName(ScatterSet s) => switch (s) {
  ScatterSet.pines => tr('Nadelwald'),
  ScatterSet.trees => tr('Laubwald'),
  ScatterSet.mountains => tr('Gebirge'),
  ScatterSet.rocks => tr('Felsen'),
  ScatterSet.palms => tr('Palmen'),
  ScatterSet.cacti => tr('Kakteen'),
  ScatterSet.houses => tr('Häuser'),
  ScatterSet.waves => tr('Wellen'),
  ScatterSet.own => tr('Gewählter Stempel'),
};
