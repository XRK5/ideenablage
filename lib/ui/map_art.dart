import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, PaintingStyle, Path, PathFillType, Rect, StrokeCap, StrokeJoin;

import 'package:flutter/services.dart' show rootBundle;

import '../map_doc.dart';
import 'map_look.dart';

/// Die Zeichnung eines mitgelieferten Stempels: Füllfläche, dünne und dicke Striche. Als Form statt als
/// Bild, damit sie in jeder Farbe und Größe scharf ist.
class StampArt {
  StampArt._(this.id, this.side, this.fill, this.thin, this.thick);
  final String id;

  /// Kantenlänge des Zeichenfelds in Zeichen-Einheiten.
  final double side;
  final Path? fill, thin, thick;

  /// Strichbreiten in Zeichen-Einheiten.
  static const _thin = 20.0, _thick = 40.0;

  /// Tatsächlich bemalter Bereich, als Anteil des Zeichenfelds (0..1).
  late final Rect bounds = () {
    Rect? r;
    for (final (p, w) in [(fill, 0.0), (thin, _thin), (thick, _thick)]) {
      if (p == null) continue;
      final b = p.getBounds().inflate(w / 2);
      r = r == null ? b : r.expandToInclude(b);
    }
    return r == null ? const Rect.fromLTWH(0, 0, 1, 1) : Rect.fromLTRB(r.left / side, r.top / side, r.right / side, r.bottom / side);
  }();

  /// Zeichnet in das Quadrat (0, 0) bis (size, size).
  void paint(Canvas c, double size, StampColors colors) {
    c.save();
    c.scale(size / side);
    if (fill != null && colors.fill != null) c.drawPath(fill!, Paint()..color = colors.fill!);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = colors.ink;
    if (thin != null) c.drawPath(thin!, stroke..strokeWidth = _thin);
    if (thick != null) c.drawPath(thick!, stroke..strokeWidth = _thick);
    c.restore();
  }

  static StampArt parse(String line) {
    final parts = line.split('|');
    Path? find(String role) {
      Path? out;
      for (final p in parts.skip(2)) {
        if (!p.startsWith(role)) continue;
        out ??= Path()..fillType = PathFillType.evenOdd;
        readPath(p, 1, out);
      }
      return out;
    }

    return StampArt._(parts[0], double.parse(parts[1]) * 20, find('f'), find('t'), find('k'));
  }

  /// Liest „M x y l dx dy … q dx dy dx dy … z“ (relativ, ganze Zahlen).
  static void readPath(String s, int start, Path into) {
    var i = start, op = 0;
    final n = s.length, v = List.filled(4, 0.0);
    double number() {
      while (i < n && s.codeUnitAt(i) == 0x20) {
        i++;
      }
      final neg = i < n && s.codeUnitAt(i) == 0x2D;
      if (neg) i++;
      var r = 0;
      while (i < n) {
        final d = s.codeUnitAt(i) - 0x30;
        if (d < 0 || d > 9) break;
        r = r * 10 + d;
        i++;
      }
      return (neg ? -r : r).toDouble();
    }

    while (i < n) {
      final c = s.codeUnitAt(i);
      if (c == 0x7A) {
        into.close();
        i++;
        continue;
      }
      if (c == 0x4D || c == 0x6C || c == 0x71) {
        op = c;
        i++;
      }
      for (var k = 0; k < (op == 0x71 ? 4 : 2); k++) {
        v[k] = number();
      }
      if (op == 0x4D) {
        into.moveTo(v[0], v[1]);
      } else if (op == 0x6C) {
        into.relativeLineTo(v[0], v[1]);
      } else {
        into.relativeQuadraticBezierTo(v[0], v[1], v[2], v[3]);
      }
    }
  }
}

class StampColors {
  const StampColors(this.ink, this.fill);
  final Color ink;
  final Color? fill;
}

enum _Group { green, stone, house }

/// Alle mitgelieferten Stempel; geladen, sobald die Landkarten zum ersten Mal gebraucht werden.
class StampLibrary {
  StampLibrary._(this._lines);
  final Map<String, String> _lines;
  final Map<String, StampArt> _art = {};

  static StampLibrary? _loaded;
  static Future<StampLibrary>? _loading;
  static StampLibrary? get loaded => _loaded;
  static Future<StampLibrary> load() => _loading ??= () async {
    return _loaded = StampLibrary.fromText(await rootBundle.loadString('assets/map_art/stamps.txt', cache: false));
  }();

  /// Nur für Tests und Werkzeuge, die keine Assets laden können.
  static void use(String text) => _loaded = fromText(text);

  static StampLibrary fromText(String text) => StampLibrary._({
    for (final l in text.split('\n'))
      if (l.isNotEmpty) l.substring(0, l.indexOf('|')): l,
  });

  Iterable<String> get ids => _lines.keys;
  bool has(String id) => _lines.containsKey(id);
  StampArt? operator [](String id) => _art[id] ??= _lines[id] == null ? _none : StampArt.parse(_lines[id]!);
  static final _none = StampArt._('', 1, null, null, null);

  static _Group _group(String id) => id.startsWith('tree') || id.startsWith('palm') || id == 'bush' || id.startsWith('cactus')
      ? _Group.green
      : id.startsWith('rocks') || const {'vulcano', 'pyramid', 'mine', 'ruins', 'skull', 'graveyard'}.contains(id)
      ? _Group.stone
      : _Group.house;

  /// Farben eines Stempels im Stil [look]. [plain]: ohne Füllung wie vor 1.26.0.
  static StampColors colors(String id, MapLook look, {int? tint, bool plain = false}) {
    var ink = plain ? const Color(0xFF2A2A2A) : look.stampInk;
    if (tint != null) {
      // Auf dunklem Grund hell bleiben.
      final t = Color(tint);
      ink = look.stampInk.computeLuminance() > .5 ? Color.lerp(t, const Color(0xFFFFFFFF), .55)! : t;
    }
    if (plain) return StampColors(ink, null);
    if (id.startsWith('lake')) return StampColors(ink, look.river);
    final fill = switch (_group(id)) {
      _Group.green => look.green,
      _Group.stone => look.stone,
      _Group.house => look.house,
    };
    return StampColors(ink, tint == null ? fill : Color.lerp(fill, Color(tint), .18));
  }
}

typedef _CellKey = (String asset, bool flip, int? tint);

/// Alle Stempel einer Karte auf einem gemeinsamen Bild, damit auch tausende Bäume in einem Zug gezeichnet
/// werden. Wird neu gemalt, wenn andere Stempel dazukommen oder stark gezoomt wird.
class StampSheet {
  ui.Image? _image;
  final Map<_CellKey, (Rect, int)> _cells = {};
  Object? _look;
  bool _plain = false;

  /// Größer als so viele Pixel wird direkt gezeichnet statt vom Sammelbild.
  static const _maxCell = 256;

  void dispose() {
    _image?.dispose();
    _image = null;
    _cells.clear();
  }

  static int _level(double px) {
    var l = 32;
    while (l < px && l < _maxCell) {
      l *= 2;
    }
    return l;
  }

  void _prepare(StampLibrary lib, MapLook look, bool plain, List<MapStamp> stamps, double pxPerUnit) {
    if (!identical(look, _look) || plain != _plain) {
      dispose();
      _look = look;
      _plain = plain;
    }
    final need = <_CellKey, int>{};
    for (final s in stamps) {
      final px = s.size * mapUnits * pxPerUnit;
      if (px > _maxCell || s.ownImage != null || !lib.has(s.asset)) continue;
      final key = (s.asset, s.flip, s.tint), l = _level(px);
      if ((need[key] ?? 0) < l) need[key] = l;
    }
    var ok = true;
    for (final e in need.entries) {
      final have = _cells[e.key]?.$2 ?? 0;
      if (have < e.value || have > e.value * 2) {
        ok = false;
        break;
      }
    }
    if (ok) return;
    // Passt nicht alles auf ein Bild, werden alle etwas gröber.
    const width = 2048;
    var shrink = 0;
    late List<(_CellKey, int, int, int)> place;
    late int height;
    while (true) {
      place = [];
      final list = [for (final e in need.entries) (e.key, math.max(16, e.value >> shrink))]..sort((a, b) => b.$2.compareTo(a.$2));
      var x = 0, y = 0, row = 0;
      for (final (k, l) in list) {
        if (x + l + 2 > width) {
          x = 0;
          y += row + 2;
          row = 0;
        }
        if (row == 0) row = l;
        place.add((k, l, x, y));
        x += l + 2;
      }
      height = y + row + 2;
      if (height <= 2048 || shrink > 3) break;
      shrink++;
    }
    final rec = ui.PictureRecorder(), c = Canvas(rec);
    _cells.clear();
    for (final (k, l, x, y) in place) {
      final (asset, flip, tint) = k;
      c.save();
      c.translate(x + 1.0 + (flip ? l : 0), y + 1.0);
      if (flip) c.scale(-1, 1);
      lib[asset]!.paint(c, l.toDouble(), StampLibrary.colors(asset, look, tint: tint, plain: plain));
      c.restore();
      _cells[k] = (Rect.fromLTWH(x + 1.0, y + 1.0, l.toDouble(), l.toDouble()), l << shrink);
    }
    final pic = rec.endRecording();
    _image?.dispose();
    _image = pic.toImageSync(width, height);
    pic.dispose();
  }

  Float32List _xf = Float32List(256), _src = Float32List(256);

  /// Zeichnet [stamps] in ihrer Reihenfolge. [pxPerUnit]: Bildschirm-Pixel je Karten-Einheit, [area]:
  /// sichtbarer Teil der Karte, [vector]: alles als Form zeichnen (Export).
  void paint(
    Canvas c,
    List<MapStamp> stamps, {
    required StampLibrary lib,
    required MapLook look,
    required double mapHeight,
    required double pxPerUnit,
    required Rect area,
    bool plain = false,
    bool vector = false,
    ui.Image? Function(String file)? own,
  }) {
    if (stamps.isEmpty) return;
    if (!vector) _prepare(lib, look, plain, stamps, pxPerUnit);
    var n = 0;
    final smooth = Paint()..filterQuality = ui.FilterQuality.medium;
    void flush() {
      if (n == 0) return;
      c.drawRawAtlas(_image!, Float32List.sublistView(_xf, 0, n), Float32List.sublistView(_src, 0, n), null, null, null, smooth);
      n = 0;
    }

    for (final s in stamps) {
      final size = s.size * mapUnits, x = s.x * mapUnits, y = s.y * mapHeight, reach = size * .71;
      if (x + reach < area.left || x - reach > area.right || y + reach < area.top || y - reach > area.bottom) continue;
      final cell = vector ? null : _cells[(s.asset, s.flip, s.tint)];
      final deg = s.degrees;
      if (cell != null && size * pxPerUnit <= _maxCell) {
        final r = cell.$1, k = size / r.width, a = deg * math.pi / 180;
        final co = deg == 0 ? k : math.cos(a) * k, si = deg == 0 ? 0.0 : math.sin(a) * k, h = r.width / 2;
        if (n + 4 > _xf.length) {
          _xf = Float32List(_xf.length * 2)..setAll(0, _xf);
          _src = Float32List(_src.length * 2)..setAll(0, _src);
        }
        _xf[n] = co;
        _xf[n + 1] = si;
        _xf[n + 2] = x - co * h + si * h;
        _xf[n + 3] = y - si * h - co * h;
        _src[n] = r.left;
        _src[n + 1] = r.top;
        _src[n + 2] = r.right;
        _src[n + 3] = r.bottom;
        n += 4;
        continue;
      }
      flush();
      c.save();
      c.translate(x, y);
      if (deg != 0) c.rotate(deg * math.pi / 180);
      if (s.flip) c.scale(-1, 1);
      final file = s.ownImage;
      if (file != null) {
        final img = own?.call(file);
        if (img != null) {
          final big = math.max(img.width, img.height), w = size * img.width / big, h = size * img.height / big;
          c.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromCenter(center: Offset.zero, width: w, height: h),
            smooth,
          );
        }
      } else if (lib.has(s.asset)) {
        c.translate(-size / 2, -size / 2);
        lib[s.asset]!.paint(c, size, StampLibrary.colors(s.asset, look, tint: s.tint, plain: plain));
      }
      c.restore();
    }
    flush();
  }
}
