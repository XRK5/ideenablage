import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../i18n.dart';
import '../map_doc.dart';
import '../map_geometry.dart';
import '../map_texture.dart';
import 'map_art.dart';
import 'map_legend.dart';
import 'map_look.dart';
import 'map_text.dart';

/// Umriss einer Linie, fertig zum Zeichnen.
class LineArt {
  LineArt._(this.line, this.center, this.edge, this.core, this.dashes, this.bounds);
  final MapLine line;

  /// Feiner Linienzug in der Mitte.
  final List<Offset> center;

  /// Fluss: Fläche mit Rand; Straße: Mittellinie; Grenze und Handelsweg: einzelne Striche.
  final Path? edge, core, dashes;
  final Rect bounds;

  static final _cache = Expando<LineArt>();
  static LineArt of(MapLine l) => _cache[l] ??= _build(l);

  static double coreWidth(MapLine l) => switch (l.kind) {
    LineKind.river => l.width * 1.75,
    LineKind.road => l.width * 1.3,
    LineKind.trade => l.width * 1.05,
    LineKind.border => l.width * .95,
  };
  static const riverEdge = 2.6, roadEdge = 2.2;

  static LineArt _build(MapLine l) {
    final c = l.curved ? smoothLine(l.points) : l.points;
    final w = coreWidth(l), box = boundsOf(c).inflate(w * 1.4 + 6);
    if (l.kind == LineKind.river) {
      return LineArt._(l, c, ribbon(c, w, riverEdge, l.widen), ribbon(c, w, 0, l.widen), null, box);
    }
    if (l.kind == LineKind.road) {
      final p = Path()..addPolygon(c, false);
      return LineArt._(l, c, p, p, null, box);
    }
    final k = l.width / 4;
    return LineArt._(l, c, null, null, l.kind == LineKind.trade ? dash(c, [.01, 12 * math.max(.7, k)]) : dash(c, borderDash(k)), box);
  }

  static List<double> borderDash(double k) => [15 * k, 8 * k, 3 * k, 8 * k];

  /// Band mit runden Enden, auf Wunsch von der Quelle zur Mündung breiter.
  static Path ribbon(List<Offset> c, double width, double grow, bool widen) {
    final n = c.length;
    if (n < 2) return Path();
    final total = math.max(1.0, lineLength(c));
    final left = <Offset>[], right = <Offset>[];
    double half(double t) => (widen ? width * (.22 + math.pow(t, .8)) : width) / 2 + grow;
    var s = 0.0;
    for (var i = 0; i < n; i++) {
      if (i > 0) s += (c[i] - c[i - 1]).distance;
      final d = c[math.min(n - 1, i + 1)] - c[math.max(0, i - 1)], len = d.distance, h = half(s / total);
      final nrm = len == 0 ? const Offset(0, 1) : Offset(-d.dy / len, d.dx / len);
      left.add(c[i] + nrm * h);
      right.add(c[i] - nrm * h);
    }
    // Halbkreis um das Ende, gleicher Umlaufsinn wie das Band.
    List<Offset> cap(Offset from, Offset mid) {
      final d = from - mid;
      return [
        for (var k = 1; k < 8; k++)
          mid + Offset(d.dx * math.cos(-k * math.pi / 8) - d.dy * math.sin(-k * math.pi / 8), d.dx * math.sin(-k * math.pi / 8) + d.dy * math.cos(-k * math.pi / 8)),
      ];
    }

    return Path()..addPolygon([...left, ...cap(left.last, c.last), ...right.reversed, ...cap(right.first, c.first)], true);
  }

  /// Striche und Lücken abwechselnd nach [pattern].
  static Path dash(List<Offset> c, List<double> pattern) {
    final out = Path();
    var on = true, k = 0, left = pattern[0], started = false;
    for (var i = 1; i < c.length; i++) {
      var a = c[i - 1];
      final b = c[i];
      var len = (b - a).distance;
      if (len == 0) continue;
      final dir = (b - a) / len;
      while (len > 0) {
        final step = math.min(len, left);
        if (on) {
          if (!started) out.moveTo(a.dx, a.dy);
          started = true;
          out.lineTo(a.dx + dir.dx * step, a.dy + dir.dy * step);
        }
        a += dir * step;
        len -= step;
        left -= step;
        if (left <= 1e-6) {
          on = !on;
          started = false;
          k = (k + 1) % pattern.length;
          left = pattern[k];
        }
      }
    }
    return out;
  }
}

/// Umriss eines Reichs.
class RealmArt {
  RealmArt._(this.outline, this.path, this.bounds);
  final List<Offset> outline;
  final Path path;
  final Rect bounds;
  static final _cache = Expando<RealmArt>();
  static RealmArt of(MapRealm r) => _cache[r] ??= () {
    final o = smoothLine(r.points, closed: true, step: 9);
    return RealmArt._(o, Path()..addPolygon(o, true), boundsOf(o));
  }();
}

/// Papierstruktur, einmal je Sitzung aus dem mitgelieferten Pergament berechnet.
class MapPaper {
  static ui.Image? image;
  static Future<void>? _loading;
  static Future<void> load() => _loading ??= () async {
    final data = await rootBundle.load('assets/parchment/parchmentBasic.jpg');
    await fromBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }();

  static Future<void> fromBytes(Uint8List jpg) async {
    const n = 768;
    final codec = await ui.instantiateImageCodec(jpg, targetWidth: n, targetHeight: n);
    final img = (await codec.getNextFrame()).image;
    codec.dispose();
    final px = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    img.dispose();
    final s = PixelSurface(() {})..set(paperDetail(px, n), n, n);
    await s.settled();
    image = s.image;
  }
}

/// Bild aus berechneten Pixeln. Mit Impeller sofort da, mit Skia einen Augenblick später; bis dahin bleibt
/// das vorige stehen. Kommen Änderungen schneller als sie fertig werden, zählt nur die letzte.
class PixelSurface {
  PixelSurface(this._ready);
  final void Function() _ready;
  ui.Image? image;
  static bool _instant = true;
  bool _busy = false, _gone = false;
  (Uint8List, int, int)? _next;
  Completer<void>? _waiting;

  void set(Uint8List px, int w, int h) {
    if (_instant) {
      try {
        _take(ui.decodeImageFromPixelsSync(px, w, h, ui.PixelFormat.rgba8888));
        return;
      } catch (_) {
        _instant = false;
      }
    }
    if (_busy) {
      _next = (px, w, h);
      return;
    }
    _busy = true;
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, (img) {
      _busy = false;
      if (_gone) {
        img.dispose();
        return;
      }
      _take(img);
      _ready();
      final n = _next;
      _next = null;
      if (n != null) {
        set(n.$1, n.$2, n.$3);
      } else {
        _waiting?.complete();
        _waiting = null;
      }
    });
  }

  void _take(ui.Image img) {
    image?.dispose();
    image = img;
  }

  /// Fertig, wenn nichts mehr aussteht (Export, Tests).
  Future<void> settled() => _busy ? (_waiting ??= Completer()).future : Future.value();

  void dispose() {
    _gone = true;
    image?.dispose();
    image = null;
  }
}

/// Alles, was zum Zeichnen einer Karte berechnet ist. Rechnet nur neu, was sich geändert hat: Teile der
/// Karte sind unveränderlich, ein anderes Objekt heißt „geändert“.
class MapScene {
  MapScene(this.map);
  WorldMap map;

  /// Zählt hoch, wenn ein Bild fertig wurde und neu gezeichnet werden soll.
  final ValueNotifier<int> tick = ValueNotifier(0);
  void _repaint() => tick.value++;

  /// Größe der Karte in Einheiten.
  Size size = Size.zero;
  MapLook look = MapLook.parchment;

  /// Bild unter der Karte (eigenes Bild), sonst null.
  ui.Image? background;

  // Küste
  CoastField? coast;
  LandMask? _mask;
  double _rough = -1;
  Path? landPath;
  Path _coastTicks = Path();
  List<Path> _rings = const [];
  late final PixelSurface _sea = PixelSurface(_repaint), _land = PixelSurface(_repaint);
  LandTexture? _landTex;
  TerrainGrid? _terrain;
  MapLook? _seaLook, _landLook, _ringLook;
  TerrainMarks? _marks;
  int _coastVersion = 0, _ringVersion = -1, _marksVersion = -1;
  TerrainGrid? _marksTerrain;
  bool _marksLand = false;
  TerrainGrid? _outlineOf;
  Path _outline = Path();
  final Map<String, (MapRealm, int, RealmGlow?, PixelSurface)> _glows = {};
  final StampSheet stamps = StampSheet();

  void dispose() {
    _sea.dispose();
    _land.dispose();
    for (final g in _glows.values) {
      g.$4.dispose();
    }
    stamps.dispose();
    tick.dispose();
    _texts.forEach((_, t) => t.dispose());
    _texts.clear();
  }

  /// Fertig, wenn alle Bilder da sind.
  Future<void> settled() => Future.wait([_sea.settled(), _land.settled(), for (final g in _glows.values) g.$4.settled()]);

  /// Bringt alles auf den Stand der Karte. [landDirty], [terrainDirty]: nur dort wurde gerade gemalt;
  /// [quick]: mitten im Pinselstrich, Feinheiten kommen danach.
  void sync(WorldMap m, Size mapSize, {GridRect? landDirty, GridRect? terrainDirty, bool quick = false}) {
    map = m;
    final resized = size != mapSize;
    size = mapSize;
    look = MapLook.of(m.style);
    final drawn = background == null;
    final needCoast = drawn || m.land != null || m.terrain != null || m.realms.isNotEmpty;
    if (!needCoast) {
      landPath = null;
      return;
    }

    // Küste
    final mask = m.land ?? _fullLand(size);
    var field = coast;
    if (field == null || resized || field.seed != m.seed) {
      coast = field = CoastField(width: size.width, height: size.height, mask: mask, seed: m.seed, rough: m.rough);
      _landTex = null;
      _coastChanged(m);
    } else if (!identical(mask, _mask) || m.rough != _rough) {
      if (m.rough != _rough) field.rough = m.rough;
      if (landDirty != null && m.rough == _rough) {
        field.maskChanged(mask, landDirty);
      } else {
        field.setMask(mask);
      }
      _coastChanged(m);
    }
    _mask = mask;
    _rough = m.rough;

    // Uferlinien und Meer
    if (m.land != null && !quick && (_ringVersion != _coastVersion || !identical(_ringLook, look))) {
      final dist = field.shoreDistance();
      _rings = [
        for (final (at, _) in look.rings)
          Path()..let((p) {
            for (final o in CoastField.shoreRing(dist, field!.dnx, field.dny, at)) {
              p.addPolygon(_offsets(o), true);
            }
          }),
      ];
      if (drawn) {
        _sea.set(seaPixels(field, dist, look), field.dnx, field.dny);
        _seaLook = look;
      }
      _ringVersion = _coastVersion;
      _ringLook = look;
    }

    // Land mit Gelände
    var tex = _landTex;
    if (tex == null || !identical(tex.look, look)) {
      tex = _landTex = LandTexture(field, look)..render(m.terrain);
      _land.set(tex.pixels, tex.width, tex.height);
      _landLook = look;
    } else if (!identical(m.terrain, _terrain)) {
      tex.render(m.terrain, terrainDirty == null || m.terrain == null ? null : tex.areaOf(terrainDirty, m.terrain!));
      _land.set(tex.pixels, tex.width, tex.height);
    }
    _terrain = m.terrain;
    final land = m.land != null;
    if (m.terrain == null) {
      _marks = null;
      _marksTerrain = null;
    } else if (!identical(_marksTerrain, m.terrain) || (_marksVersion != _coastVersion && !quick) || _marksLand != land) {
      _marks = TerrainMarks.of(m.terrain!, field, land: land);
      _marksTerrain = m.terrain;
      _marksVersion = _coastVersion;
      _marksLand = land;
    }

    if (identical(look, MapLook.blueprint) && !quick && !identical(_outlineOf, m.terrain)) {
      _outlineOf = m.terrain;
      _outline = m.terrain == null ? Path() : _terrainOutline(m.terrain!, field);
    }

    // Reiche
    _glows.removeWhere((id, g) {
      final gone = !m.realms.any((r) => r.id == id);
      if (gone) g.$4.dispose();
      return gone;
    });
    for (final r in m.realms) {
      final old = _glows[r.id];
      if (old != null && identical(old.$1, r) && (old.$2 == _coastVersion || quick)) continue;
      final o = RealmArt.of(r).outline;
      final g = RealmGlow.of([for (final p in o) ...[p.dx, p.dy]], field, clipLand: r.coast && land, color: r.color, alpha: r.alpha);
      final surface = old?.$4 ?? PixelSurface(_repaint);
      if (g != null) surface.set(g.pixels, g.w, g.h);
      _glows[r.id] = (r, _coastVersion, g, surface);
    }
  }

  static final _tracer = ContourTracer();

  /// Gestrichelter Umriss je Gelände, leicht verwackelt wie die Flächen selbst.
  Path _terrainOutline(TerrainGrid t, CoastField field) {
    final out = Path(), kx = size.width / t.cols, ky = size.height / t.rows, w = t.cols + 2, h = t.rows + 2;
    for (final g in t.layers.values) {
      final f = Float32List(w * h), cells = g.cells;
      for (var j = 0; j < t.rows; j++) {
        for (var i = 0; i < t.cols; i++) {
          f[(j + 1) * w + i + 1] = cells[j * t.cols + i].toDouble();
        }
      }
      for (final o in _tracer.trace(f, w, h, 7.5, x0: -.5, y0: -.5)) {
        if (o.length < 24) continue;
        final ps = [
          for (var i = 0; i + 1 < o.length; i += 2)
            if (field.wobbleAt(o[i] * kx, o[i + 1] * ky) case (final a, final b)) Offset(o[i] * kx - a * 16, o[i + 1] * ky - b * 16),
        ];
        ps.add(ps.first);
        out.addPath(LineArt.dash(ps, const [9, 6]), Offset.zero);
      }
    }
    return out;
  }

  static LandMask? _full;
  static LandMask _fullLand(Size s) {
    final a = s.height / s.width;
    if (_full != null && (_full!.grid.rows / _full!.grid.cols - a).abs() < .01) return _full!;
    return _full = LandMask.filled(a, land: true);
  }

  static List<Offset> _offsets(Float32List o) => [for (var i = 0; i + 1 < o.length; i += 2) Offset(o[i], o[i + 1])];

  void _coastChanged(WorldMap m) {
    _coastVersion++;
    if (m.land == null) {
      landPath = null;
      _coastTicks = Path();
      return;
    }
    final p = Path()..fillType = PathFillType.evenOdd, ticks = Path();
    for (final o in coast!.outlines()) {
      p.addPolygon(_offsets(o), true);
      _ticks(o, ticks);
    }
    landPath = p;
    _coastTicks = ticks;
  }

  /// Kurze Striche vom Ufer ins Wasser (Tusche).
  void _ticks(Float32List o, Path into) {
    var walk = 0.0;
    for (var i = 0; i + 3 < o.length; i += 2) {
      final dx = o[i + 2] - o[i], dy = o[i + 3] - o[i + 1], len = math.sqrt(dx * dx + dy * dy);
      walk += len;
      if (walk < 6.5 || len == 0) continue;
      walk = 0;
      // Land liegt links der Laufrichtung.
      final nx = -dy / len, ny = dx / len, l = 4 + 3.0 * ((i * 7919) % 97) / 97;
      into
        ..moveTo(o[i], o[i + 1])
        ..lineTo(o[i] + nx * l, o[i + 1] + ny * l);
    }
  }

  // ---- Zeichnen (Leinwand in Karten-Einheiten) ----

  /// Bildpunkt → Karten-Einheit für Flächen, deren Punkte [step] Einheiten auseinander liegen.
  static Float64List _texture(double step) {
    final o = -CoastField.margin * CoastField.step - step / 2;
    return Float64List.fromList([step, 0, 0, 0, 0, step, 0, 0, 0, 0, 1, 0, o, o, 0, 1]);
  }

  /// Ändert sich genau dann, wenn der Untergrund anders aussieht.
  Object get groundKey => (landPath, _sea.image, _land.image, look, background, MapPaper.image, map.shoreLines, _marks, _rings, _outline, size);

  /// Untergrund: Meer, Land, Gelände, Papier und Küste.
  void paintGround(Canvas c, {double pxPerUnit = 1}) {
    final sheet = Offset.zero & size, look = this.look;
    final land = landPath, drawn = background == null;
    if (background != null) {
      final b = background!;
      c.drawImageRect(b, Rect.fromLTWH(0, 0, b.width.toDouble(), b.height.toDouble()), sheet, Paint()..filterQuality = FilterQuality.medium);
      if (land == null && map.terrain == null) return;
    } else if (land != null && _sea.image != null && identical(_seaLook, look)) {
      c.drawRect(
        sheet,
        Paint()..shader = ImageShader(_sea.image!, TileMode.clamp, TileMode.clamp, _texture(CoastField.dstep), filterQuality: FilterQuality.low),
      );
    } else {
      c.drawRect(sheet, Paint()..color = land == null ? look.land : look.sea);
    }

    // Uferlinien
    if (land != null && map.shoreLines) {
      if (identical(look, MapLook.inkLook)) {
        c.drawPath(_coastTicks, _stroke(look.ringColor.withValues(alpha: .7), 1));
      }
      for (var i = 0; i < _rings.length && i < look.rings.length; i++) {
        c.drawPath(_rings[i], _stroke(look.ringColor.withValues(alpha: look.rings[i].$2), look.ringWidth));
      }
    }

    // Land
    if (_land.image != null && identical(_landLook, look) && (drawn || land != null || map.terrain != null)) {
      final fill = Paint()
        ..shader = ImageShader(_land.image!, TileMode.clamp, TileMode.clamp, _texture(CoastField.step), filterQuality: FilterQuality.low);
      if (land != null) {
        c.drawPath(land, fill);
      } else if (drawn) {
        c.drawRect(sheet, fill);
      }
    }
    final marks = _marks;
    if (marks != null) {
      final strong = identical(look, MapLook.inkLook) || identical(look, MapLook.blueprint);
      final ink = look.stampInk.withValues(alpha: strong ? .75 : .34);
      if (marks.lines.isNotEmpty) c.drawRawPoints(ui.PointMode.lines, marks.lines, _stroke(ink, 1.15));
      if (marks.dots.isNotEmpty) c.drawRawPoints(ui.PointMode.points, marks.dots, _stroke(ink, strong ? 2.2 : 2.4));
    }

    if (identical(look, MapLook.blueprint) && map.terrain != null) {
      if (land != null) {
        c.save();
        c.clipPath(land);
      }
      c.drawPath(_outline, _stroke(look.stampInk.withValues(alpha: .42), 1.3));
      if (land != null) c.restore();
    }

    // Papier und Blaupausen-Raster
    final paper = MapPaper.image;
    if (paper != null && look.paper > 0 && drawn) {
      final side = math.max(size.width, size.height);
      c.drawImageRect(
        paper,
        Rect.fromLTWH(0, 0, paper.width * size.width / side, paper.height * size.height / side),
        sheet,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, look.paper),
      );
    }
    if (identical(look, MapLook.blueprint) && drawn) _blueprintGrid(c);
    if (land != null) {
      if (identical(look, MapLook.colorful)) {
        // Strand: heller Streifen innen an der Küste.
        c.save();
        c.clipPath(land);
        c.drawPath(land, _stroke(const Color(0xA6F0E0B0), 13));
        c.restore();
      }
      c.drawPath(land, _stroke(look.coast, look.coastWidth));
    }
  }

  void _blueprintGrid(Canvas c) {
    for (final (step, a) in [(40.0, .12), (200.0, .2)]) {
      final ps = <double>[];
      for (var x = step; x < size.width; x += step) {
        ps..add(x)..add(0)..add(x)..add(size.height);
      }
      for (var y = step; y < size.height; y += step) {
        ps..add(0)..add(y)..add(size.width)..add(y);
      }
      c.drawRawPoints(ui.PointMode.lines, Float32List.fromList(ps), _stroke(Color.fromRGBO(160, 195, 240, a), 1.2));
    }
  }

  static Paint _stroke(Color color, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = width
    ..color = color;

  /// Reiche: Farbe, die zur Grenze hin kräftiger wird, und die Grenzlinie.
  void paintRealms(Canvas c, Rect area) {
    final land = landPath;
    for (final r in map.realms) {
      final art = RealmArt.of(r), g = _glows[r.id];
      final glow = g?.$3, img = g?.$4.image;
      if (glow == null || img == null || !art.bounds.overlaps(area)) continue;
      c.save();
      if (r.coast && land != null) c.clipPath(land);
      c.clipPath(art.path);
      const s = CoastField.dstep, m = CoastField.margin * CoastField.step;
      c.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromLTWH(glow.x0 * s - m - s / 2, glow.y0 * s - m - s / 2, glow.w * s, glow.h * s),
        Paint()..filterQuality = FilterQuality.low,
      );
      c.restore();
    }
  }

  void paintLines(Canvas c, Rect area) => paintLineList(c, [
    for (final l in map.lines)
      if (LineArt.of(l).bounds.overlaps(area)) LineArt.of(l),
  ]);

  void paintLineList(Canvas c, List<LineArt> all) {
    final land = landPath, look = this.look;
    // Flüsse zuerst, Wege laufen darüber.
    for (final rivers in [true, false]) {
      final show = [
        for (final a in all)
          if ((a.line.kind == LineKind.river) == rivers) a,
      ];
      if (show.isEmpty) continue;
      if (rivers) {
        c.save();
        if (land != null) c.clipPath(land);
        // Erst alle Ränder, dann alle Füllungen: Zuflüsse münden ohne Strich dazwischen.
        for (final a in show) {
          c.drawPath(a.edge!, Paint()..color = _own(a.line, look.riverEdge, dark: true));
        }
        for (final a in show) {
          c.drawPath(a.core!, Paint()..color = _own(a.line, look.river));
        }
        c.restore();
        continue;
      }
      for (final a in show) {
        if (a.line.kind == LineKind.road) c.drawPath(a.edge!, _stroke(_own(a.line, look.roadEdge, dark: true), LineArt.coreWidth(a.line) + LineArt.roadEdge * 2));
      }
      for (final a in show) {
        final w = LineArt.coreWidth(a.line);
        if (a.line.kind == LineKind.road) {
          c.drawPath(a.core!, _stroke(_own(a.line, look.road), w));
        } else {
          c.drawPath(a.dashes!, _stroke(_own(a.line, a.line.kind == LineKind.border ? look.border : look.roadEdge), w));
        }
      }
    }
  }

  static Color _own(MapLine l, Color normal, {bool dark = false}) {
    if (l.color == null) return normal;
    final c = Color(l.color!);
    return dark ? Color.lerp(c, const Color(0xFF000000), .45)! : c;
  }

  final Map<String, MapTextArt> _texts = {};
  MapLook? _textLook;
  MapTextArt textArt(MapText t) {
    if (!identical(_textLook, look)) {
      _texts.forEach((_, a) => a.dispose());
      _texts.clear();
      _textLook = look;
    }
    final old = _texts[t.id];
    if (old != null && identical(old.text, t)) return old;
    old?.dispose();
    var ink = look.ink;
    if (t.color != null) ink = look.ink.computeLuminance() > .5 ? Color.lerp(Color(t.color!), const Color(0xFFFFFFFF), .55)! : Color(t.color!);
    return _texts[t.id] = MapTextArt.layout(t, ink: ink, halo: look.halo);
  }

  void paintTexts(Canvas c, Rect area) {
    for (final t in map.texts) {
      final a = textArt(t);
      if (a.bounds.overlaps(area)) a.paint(c);
    }
  }

  MapLegendArt? _legendArt;
  Object? _legendFor;

  /// Legende und Maßstab, neu gesetzt nur bei einer Änderung.
  MapLegendArt? get legendArt {
    final l = map.legend;
    if (l == null) return null;
    final kinds = {for (final x in map.lines) x.kind};
    final key = (l, look, size, I18n.lang, kinds.fold<int>(0, (v, k) => v | 1 << k.index));
    if (_legendFor != key) {
      _legendFor = key;
      _legendArt = MapLegendArt.of(l, kinds, look, size);
    }
    return _legendArt;
  }

  /// Karten von vor 1.27.0 behalten ihr Aussehen: Stempel ohne Füllung.
  bool get plainStamps => map.chosenStyle == null;

  void paintStamps(Canvas c, Rect area, {required double px, bool vector = false, List<MapStamp>? only, ui.Image? Function(String file)? own}) {
    final lib = StampLibrary.loaded;
    if (lib == null) return;
    stamps.paint(c, only ?? map.stamps, lib: lib, look: look, mapHeight: size.height, pxPerUnit: px, area: area, plain: plainStamps, vector: vector, own: own);
  }

  /// Eine Ebene (ohne Pins, die haben immer dieselbe Größe auf dem Bildschirm).
  void paintLayer(Canvas c, MapLayer l, Rect area, {required double px, bool vector = false, ui.Image? Function(String file)? own}) {
    switch (l) {
      case MapLayer.realms:
        paintRealms(c, area);
      case MapLayer.lines:
        paintLines(c, area);
      case MapLayer.stamps:
        paintStamps(c, area, px: px, vector: vector, own: own);
      case MapLayer.legend:
        legendArt?.paint(c);
      case MapLayer.texts:
        paintTexts(c, area);
      case MapLayer.pins:
        break;
    }
  }
}

extension on Path {
  void let(void Function(Path p) f) => f(this);
}

/// Nur für Tests und Werkzeuge: Papier aus einer Datei.
Future<void> loadPaperFile(String path) async => MapPaper.fromBytes(await File(path).readAsBytes());
