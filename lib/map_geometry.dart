import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'map_doc.dart';

// Rechenteil der gezeichneten Karten: aus dem groben Land-Raster wird eine natürliche Küste, dazu der
// Abstand zum Ufer (Uferlinien, flaches Wasser), glatte Linien und Trefferprüfung.
// Ohne Oberfläche, damit es auch im Hintergrund laufen kann.

/// Weiches Zufallsmuster in mehreren Größen, Werte etwa −1..1. [cell] = Abstand der Punkte in Einheiten,
/// [scale] = Größe der gröbsten Flecken.
Float32List fractalNoise(int nx, int ny, double cell, {required double scale, int octaves = 4, double gain = .5, required int seed}) {
  final out = Float32List(nx * ny);
  final ix = Int32List(nx), wx = Float32List(nx), row0 = Float32List(nx), row1 = Float32List(nx);
  var amp = 1.0, total = 0.0;
  for (var o = 0; o < octaves; o++) {
    final f = cell / scale * (1 << o);
    final cols = (nx * f).ceil() + 2, rows = (ny * f).ceil() + 2;
    final rnd = math.Random(seed * 7919 + o * 104729);
    final lattice = Float32List(cols * rows);
    for (var i = 0; i < lattice.length; i++) {
      lattice[i] = rnd.nextDouble() * 2 - 1;
    }
    for (var i = 0; i < nx; i++) {
      final x = i * f, k = x.floor(), t = x - k;
      ix[i] = k;
      wx[i] = t * t * (3 - 2 * t);
    }
    void row(int r, Float32List into) {
      final base = r * cols;
      for (var i = 0; i < nx; i++) {
        final a = lattice[base + ix[i]], b = lattice[base + ix[i] + 1];
        into[i] = a + (b - a) * wx[i];
      }
    }

    var have = -1;
    for (var j = 0; j < ny; j++) {
      final y = j * f, k = y.floor(), t = y - k, w = t * t * (3 - 2 * t);
      if (k != have) {
        row(k, row0);
        row(k + 1, row1);
        have = k;
      }
      final base = j * nx;
      for (var i = 0; i < nx; i++) {
        out[base + i] += amp * (row0[i] + (row1[i] - row0[i]) * w);
      }
    }
    total += amp;
    amp *= gain;
  }
  final k = 1.6 / total;
  for (var i = 0; i < out.length; i++) {
    out[i] *= k;
  }
  return out;
}

/// Bereich von Rasterpunkten [x0, x1) × [y0, y1).
class GridRect {
  const GridRect(this.x0, this.y0, this.x1, this.y1);
  final int x0, y0, x1, y1;
  bool get isEmpty => x1 <= x0 || y1 <= y0;
  GridRect union(GridRect o) =>
      isEmpty ? o : o.isEmpty ? this : GridRect(math.min(x0, o.x0), math.min(y0, o.y0), math.max(x1, o.x1), math.max(y1, o.y1));
  GridRect grow(int d) => GridRect(x0 - d, y0 - d, x1 + d, y1 + d);
  GridRect clip(int w, int h) => GridRect(math.max(0, x0), math.max(0, y0), math.min(w, x1), math.min(h, y1));
}

/// Umrisse, an denen [f] den Wert [level] kreuzt, als geschlossene Linienzüge x, y, x, y …
/// Punkt (i, j) liegt bei (x0 + i·step, y0 + j·step). Der Rand von [f] muss unter [level] liegen.
class ContourTracer {
  Int32List _next = Int32List(0);

  List<Float32List> trace(Float32List f, int nx, int ny, double level, {double x0 = 0, double y0 = 0, double step = 1, double flat = .1}) {
    if (_next.length != nx * ny * 2) _next = Int32List(nx * ny * 2)..fillRange(0, nx * ny * 2, -1);
    final next = _next;
    final starts = <int>[];
    // Kantennummern: 2·Punkt = Kante nach rechts, 2·Punkt+1 = Kante nach unten.
    for (var j = 0; j < ny - 1; j++) {
      var k = j * nx;
      var a = f[k] > level, d = f[k + nx] > level;
      for (var i = 0; i < nx - 1; i++, k++) {
        final b = f[k + 1] > level, c = f[k + nx + 1] > level;
        if (a == b && b == c && c == d) {
          a = b;
          d = c;
          continue;
        }
        final top = 2 * k, left = 2 * k + 1, right = 2 * k + 3, bottom = 2 * (k + nx);
        void go(int from, int to) {
          next[from] = to;
          starts.add(from);
        }

        switch ((a ? 1 : 0) | (b ? 2 : 0) | (c ? 4 : 0) | (d ? 8 : 0)) {
          case 1:
            go(left, top);
          case 2:
            go(top, right);
          case 3:
            go(left, right);
          case 4:
            go(right, bottom);
          case 5:
            if ((f[k] + f[k + 1] + f[k + nx] + f[k + nx + 1]) / 4 > level) {
              go(left, bottom);
              go(right, top);
            } else {
              go(left, top);
              go(right, bottom);
            }
          case 6:
            go(top, bottom);
          case 7:
            go(left, bottom);
          case 8:
            go(bottom, left);
          case 9:
            go(bottom, top);
          case 10:
            if ((f[k] + f[k + 1] + f[k + nx] + f[k + nx + 1]) / 4 > level) {
              go(top, left);
              go(bottom, right);
            } else {
              go(top, right);
              go(bottom, left);
            }
          case 11:
            go(bottom, right);
          case 12:
            go(right, left);
          case 13:
            go(right, top);
          case 14:
            go(top, left);
        }
        a = b;
        d = c;
      }
    }
    final out = <Float32List>[];
    var buf = Float32List(4096);
    for (final s in starts) {
      if (next[s] < 0) continue;
      var n = 0, e = s;
      double px = 0, py = 0, qx = 0, qy = 0; // letzter behaltener und letzter gesehener Punkt
      var pending = false;
      while (true) {
        final to = next[e];
        if (to < 0) break;
        next[e] = -1;
        final k = e >> 1, i = k % nx, j = k ~/ nx;
        double x, y;
        if (e.isEven) {
          final t = (level - f[k]) / (f[k + 1] - f[k]);
          x = x0 + (i + t) * step;
          y = y0 + j * step;
        } else {
          final t = (level - f[k]) / (f[k + nx] - f[k]);
          x = x0 + i * step;
          y = y0 + (j + t) * step;
        }
        if (n + 4 > buf.length) buf = Float32List(buf.length * 2)..setAll(0, buf);
        if (n == 0) {
          buf[n++] = px = x;
          buf[n++] = py = y;
        } else {
          if (pending) {
            // Der vorige Punkt darf wegfallen, wenn er fast genau auf der Geraden liegt.
            final dx = x - px, dy = y - py, len = math.sqrt(dx * dx + dy * dy);
            final off = ((qx - px) * dy - (qy - py) * dx).abs();
            if (off > flat * len || len > 6 * step) {
              buf[n++] = px = qx;
              buf[n++] = py = qy;
            }
          }
          qx = x;
          qy = y;
          pending = true;
        }
        e = to;
      }
      if (pending) {
        if (n + 2 > buf.length) buf = Float32List(buf.length * 2)..setAll(0, buf);
        buf[n++] = qx;
        buf[n++] = qy;
      }
      if (n >= 6) out.add(Float32List.fromList(Float32List.sublistView(buf, 0, n)));
    }
    return out;
  }
}

/// Abstand jedes Punkts zum nächsten Punkt mit Startwert 0, exakt in zwei Durchgängen (Felzenszwalb).
/// [sq] enthält beim Aufruf die Startwerte (Quadrat), danach den quadrierten Abstand in Rasterschritten.
void distanceTransform(Float32List sq, int nx, int ny) {
  final n = math.max(nx, ny);
  final f = Float32List(n), z = Float32List(n + 1), v = Int32List(n);
  void line(int start, int stride, int len) {
    for (var q = 0; q < len; q++) {
      f[q] = sq[start + q * stride];
    }
    var k = 0;
    v[0] = 0;
    z[0] = double.negativeInfinity;
    z[1] = double.infinity;
    for (var q = 1; q < len; q++) {
      double s;
      do {
        final r = v[k];
        s = (f[q] - f[r] + q * q - r * r) / (2 * (q - r));
      } while (s <= z[k] && --k > -1);
      k++;
      v[k] = q;
      z[k] = s;
      z[k + 1] = double.infinity;
    }
    k = 0;
    for (var q = 0; q < len; q++) {
      while (z[k + 1] < q) {
        k++;
      }
      final r = v[k], d = q - r;
      sq[start + q * stride] = f[r] + d * d;
    }
  }

  for (var i = 0; i < nx; i++) {
    line(i, nx, ny);
  }
  for (var j = 0; j < ny; j++) {
    line(j * nx, 1, nx);
  }
}

/// Die Küste einer gezeichneten Karte: aus dem Land-Raster berechnet, beim Malen nur dort neu, wo sich
/// etwas geändert hat. Gleiche Karte, gleiche Küste auf allen Geräten.
class CoastField {
  CoastField({required this.width, required this.height, required LandMask mask, required this.seed, required this.rough})
    : nx = (width / step).round() + 1 + 2 * margin,
      ny = (height / step).round() + 1 + 2 * margin {
    _wx = fractalNoise(nx, ny, step, scale: 110, octaves: 5, gain: .62, seed: seed);
    _wy = fractalNoise(nx, ny, step, scale: 110, octaves: 5, gain: .62, seed: seed + 517);
    field = Float32List(nx * ny);
    setMask(mask);
  }

  /// Abstand der Rasterpunkte in Einheiten; [margin] Punkte liegen rundum außerhalb der Karte, damit die
  /// Küste am Kartenrand nicht abknickt.
  static const step = 2.0, margin = 6;

  final double width, height;
  final int nx, ny, seed;
  double rough;

  late final Float32List _wx, _wy;

  /// Dieselben Zufallsmuster für Flecken und ausgefranste Geländeränder.
  Float32List get wobble => _wx;
  Float32List get mottle => _wy;
  late LandMask _mask;
  LandMask get mask => _mask;
  Uint8List _soft = Uint8List(0);

  /// Über 0.5 ist Land.
  late final Float32List field;

  /// So weit verschiebt die Zackigkeit die Küste höchstens etwa (Einheiten).
  double get _push => rough * 26;

  void setMask(LandMask mask) {
    _mask = mask;
    final g = mask.grid;
    if (_soft.length != g.cells.length) _soft = Uint8List(g.cells.length);
    _soften(GridRect(0, 0, g.cols, g.rows));
    _sample(GridRect(0, 0, nx, ny));
  }

  void setRough(double v) {
    rough = v;
    _sample(GridRect(0, 0, nx, ny));
  }

  /// Nach dem Malen: [dirty] sind die geänderten Zellen des Land-Rasters.
  void maskChanged(LandMask mask, GridRect dirty) {
    _mask = mask;
    final g = mask.grid;
    final soft = dirty.grow(2).clip(g.cols, g.rows);
    if (soft.isEmpty) return;
    _soften(soft);
    final sx = width / g.cols / step, sy = height / g.rows / step, reach = (_push * 1.7 / step).ceil() + 3;
    // Am Kartenrand gehört auch der Streifen außerhalb dazu.
    _sample(
      GridRect(
        soft.x0 <= 1 ? 0 : (soft.x0 * sx).floor() + margin - reach,
        soft.y0 <= 1 ? 0 : (soft.y0 * sy).floor() + margin - reach,
        soft.x1 >= g.cols - 1 ? nx : (soft.x1 * sx).ceil() + margin + reach,
        soft.y1 >= g.rows - 1 ? ny : (soft.y1 * sy).ceil() + margin + reach,
      ).clip(nx, ny),
    );
  }

  /// Treppen des Rasters glätten (5 × 5 Punkte gewichtet).
  void _soften(GridRect r) {
    final g = _mask.grid, w = g.cols, h = g.rows, src = g.cells;
    final tw = r.x1 - r.x0, y0 = r.y0 - 2, th = r.y1 - r.y0 + 4;
    final tmp = Int32List(tw * th);
    for (var j = 0; j < th; j++) {
      final row = (y0 + j).clamp(0, h - 1) * w;
      for (var i = 0; i < tw; i++) {
        final x = r.x0 + i;
        final a = x < 2 ? 0 : x - 2, b = x < 1 ? 0 : x - 1, c = x + 1 < w ? x + 1 : w - 1, d = x + 2 < w ? x + 2 : w - 1;
        tmp[j * tw + i] = src[row + a] + 4 * src[row + b] + 6 * src[row + x] + 4 * src[row + c] + src[row + d];
      }
    }
    for (var j = r.y0; j < r.y1; j++) {
      final t = (j - r.y0) * tw, o = j * w + r.x0;
      for (var i = 0; i < tw; i++) {
        final s = tmp[t + i] + 4 * tmp[t + tw + i] + 6 * tmp[t + 2 * tw + i] + 4 * tmp[t + 3 * tw + i] + tmp[t + 4 * tw + i];
        _soft[o + i] = (s * 255) >> 8;
      }
    }
  }

  /// Feld aus dem geglätteten Raster, an leicht verschobenen Stellen gelesen: So entstehen Buchten und Zacken.
  void _sample(GridRect r) {
    final g = _mask.grid, w = g.cols, h = g.rows, s = _soft;
    final kx = w / width, ky = h / height, push = _push;
    for (var j = r.y0; j < r.y1; j++) {
      final edgeY = j == 0 || j == ny - 1;
      for (var i = r.x0, k = j * nx + r.x0; i < r.x1; i++, k++) {
        if (edgeY || i == 0 || i == nx - 1) {
          field[k] = 0;
          continue;
        }
        var x = ((i - margin) * step + _wx[k] * push) * kx - .5, y = ((j - margin) * step + _wy[k] * push) * ky - .5;
        if (x < 0) x = 0;
        if (y < 0) y = 0;
        if (x > w - 1.001) x = w - 1.001;
        if (y > h - 1.001) y = h - 1.001;
        final xi = x.toInt(), yi = y.toInt(), fx = x - xi, fy = y - yi, o = yi * w + xi;
        final a = s[o] + (s[o + 1] - s[o]) * fx, b = s[o + w] + (s[o + w + 1] - s[o + w]) * fx;
        field[k] = (a + (b - a) * fy) / 255;
      }
    }
  }

  static final _tracer = ContourTracer(), _ringTracer = ContourTracer();

  /// Umrisse des Lands in Karten-Einheiten.
  List<Float32List> outlines() =>
      _tracer.trace(field, nx, ny, .5, x0: -margin * step, y0: -margin * step, step: step);

  (double, double) wobbleAt(double x, double y) {
    final i = (x / step + margin).round().clamp(0, nx - 1), j = (y / step + margin).round().clamp(0, ny - 1);
    return (_wx[j * nx + i], _wy[j * nx + i]);
  }

  bool isLand(double x, double y) {
    final i = (x / step).round() + margin, j = (y / step).round() + margin;
    if (i < 0 || j < 0 || i >= nx || j >= ny) return false;
    return field[j * nx + i] > .5;
  }

  // Abstand zum Ufer, halb so fein wie das Feld.
  int get dnx => (nx + 1) ~/ 2;
  int get dny => (ny + 1) ~/ 2;
  static const dstep = step * 2;

  /// Abstand zum Ufer in Einheiten, im Wasser oder ([onLand]) auf dem Land; auf der anderen Seite 0.
  Float32List shoreDistance({bool onLand = false}) {
    final w = dnx, h = dny, sq = Float32List(w * h);
    for (var j = 0; j < h; j++) {
      for (var i = 0; i < w; i++) {
        final k = j * 2 * nx + i * 2, v = field[k];
        if ((v > .5) != onLand) {
          sq[j * w + i] = 0;
          continue;
        }
        sq[j * w + i] = 1e9;
        if (i == 0 || j == 0 || i == w - 1 || j == h - 1) continue;
        // Direkt am Ufer zählt der Abstand bis zur Linie, nicht bis zum nächsten Rasterpunkt.
        final l = field[k - 2], r = field[k + 2], u = field[k - 2 * nx], d = field[k + 2 * nx];
        if ((l > .5) == onLand && (r > .5) == onLand && (u > .5) == onLand && (d > .5) == onLand) continue;
        final gx = (r - l) / 2, gy = (d - u) / 2, g = math.sqrt(gx * gx + gy * gy);
        final t = g < .02 ? .5 : math.min(1.0, (v - .5).abs() / g);
        sq[j * w + i] = t * t;
      }
    }
    distanceTransform(sq, w, h);
    for (var i = 0; i < sq.length; i++) {
      sq[i] = math.sqrt(sq[i]) * dstep;
    }
    return sq;
  }

  /// Uferlinien: Linien mit gleichem Abstand [at] zum Ufer.
  static List<Float32List> shoreRing(Float32List dist, int w, int h, double at) {
    // Innen (nah am Land) zählt als „über der Schwelle“, damit alle Züge geschlossen sind.
    final f = Float32List(w * h);
    for (var i = 0; i < f.length; i++) {
      f[i] = -dist[i];
    }
    for (var i = 0; i < w; i++) {
      f[i] = f[(h - 1) * w + i] = -1e6;
    }
    for (var j = 0; j < h; j++) {
      f[j * w] = f[j * w + w - 1] = -1e6;
    }
    return _ringTracer.trace(f, w, h, -at, x0: -margin * step, y0: -margin * step, step: dstep, flat: .2);
  }
}

// ---- Linien ----

/// Glatte Kurve durch alle Punkte (zentripetale Catmull-Rom-Kurve) als feiner Linienzug.
List<Offset> smoothLine(List<Offset> ps, {bool closed = false, double step = 7}) {
  // Doppelte Punkte würden die Kurve zerreißen.
  final p = <Offset>[
    for (var i = 0; i < ps.length; i++)
      if (i == 0 || (ps[i] - ps[i - 1]).distance > .5) ps[i],
  ];
  if (closed && p.length > 1 && (p.first - p.last).distance <= .5) p.removeLast();
  if (p.length < (closed ? 3 : 2)) return p;
  if (!closed && p.length == 2) return p;
  final n = p.length, out = <Offset>[p.first];
  Offset at(int i) {
    if (closed) return p[(i + n) % n];
    if (i < 0) return p[0] * 2 - p[1];
    if (i >= n) return p[n - 1] * 2 - p[n - 2];
    return p[i];
  }

  double knot(Offset a, Offset b) => math.max(.01, math.sqrt((a - b).distance));
  for (var i = 0; i < (closed ? n : n - 1); i++) {
    final a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2);
    final t1 = knot(a, b), t2 = t1 + knot(b, c), t3 = t2 + knot(c, d);
    final m = ((b - c).distance / step).ceil().clamp(2, 60);
    for (var k = 1; k <= m; k++) {
      final t = t1 + (t2 - t1) * k / m;
      final a1 = a * ((t1 - t) / t1) + b * (t / t1);
      final a2 = b * ((t2 - t) / (t2 - t1)) + c * ((t - t1) / (t2 - t1));
      final a3 = c * ((t3 - t) / (t3 - t2)) + d * ((t - t2) / (t3 - t2));
      final b1 = a1 * ((t2 - t) / t2) + a2 * (t / t2);
      final b2 = a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1));
      out.add(b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1)));
    }
  }
  if (closed) out.removeLast();
  return out;
}

double lineLength(List<Offset> ps) {
  var s = 0.0;
  for (var i = 1; i < ps.length; i++) {
    s += (ps[i] - ps[i - 1]).distance;
  }
  return s;
}

/// Abstand von [p] zur Strecke [a]–[b].
double segmentDistance(Offset p, Offset a, Offset b) {
  final d = b - a, l = d.distanceSquared;
  final t = l == 0 ? 0.0 : (((p - a).dx * d.dx + (p - a).dy * d.dy) / l).clamp(0.0, 1.0);
  return (p - a - d * t).distance;
}

/// Abstand zu einem Linienzug und Nummer der nächsten Strecke.
(double, int) polylineDistance(Offset p, List<Offset> ps, {bool closed = false}) {
  var best = double.infinity, at = 0;
  for (var i = 0; i + 1 < ps.length + (closed ? 1 : 0); i++) {
    final d = segmentDistance(p, ps[i], ps[(i + 1) % ps.length]);
    if (d < best) {
      best = d;
      at = i;
    }
  }
  return (best, at);
}

bool pointInPolygon(Offset p, List<Offset> ps) {
  var inside = false;
  for (var i = 0, j = ps.length - 1; i < ps.length; j = i++) {
    final a = ps[i], b = ps[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) && p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) inside = !inside;
  }
  return inside;
}

/// Freihand gezogene Linie auf wenige Punkte kürzen (Douglas-Peucker).
List<Offset> simplifyLine(List<Offset> ps, double tolerance) {
  if (ps.length < 3) return ps;
  final keep = List.filled(ps.length, false);
  keep[0] = keep[ps.length - 1] = true;
  final todo = [(0, ps.length - 1)];
  while (todo.isNotEmpty) {
    final (a, b) = todo.removeLast();
    var far = 0.0, at = -1;
    for (var i = a + 1; i < b; i++) {
      final d = segmentDistance(ps[i], ps[a], ps[b]);
      if (d > far) {
        far = d;
        at = i;
      }
    }
    if (far > tolerance) {
      keep[at] = true;
      todo
        ..add((a, at))
        ..add((at, b));
    }
  }
  return [
    for (var i = 0; i < ps.length; i++)
      if (keep[i]) ps[i],
  ];
}
