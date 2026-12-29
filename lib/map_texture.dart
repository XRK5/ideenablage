import 'dart:math' as math;
import 'dart:typed_data';

import 'map_doc.dart';
import 'map_geometry.dart';
import 'ui/map_look.dart';

// Farbflächen der gezeichneten Karten als Pixel: Meer mit flachem Wasser am Ufer, Land mit Gelände,
// Papierstruktur und der weiche Rand der Reiche.

/// Kachelbares feines Rauschen, Werte etwa −1..1.
Float32List tileNoise(int n, {required int cells, int octaves = 2, required int seed}) {
  final out = Float32List(n * n);
  var amp = 1.0, total = 0.0;
  for (var o = 0; o < octaves; o++) {
    final c = cells << o, rnd = math.Random(seed + o * 31), l = Float32List(c * c);
    for (var i = 0; i < l.length; i++) {
      l[i] = rnd.nextDouble() * 2 - 1;
    }
    for (var j = 0; j < n; j++) {
      final y = j * c / n, y0 = y.floor(), ty = y - y0, wy = ty * ty * (3 - 2 * ty), a = (y0 % c) * c, b = ((y0 + 1) % c) * c;
      for (var i = 0; i < n; i++) {
        final x = i * c / n, x0 = x.floor(), tx = x - x0, wx = tx * tx * (3 - 2 * tx), p = x0 % c, q = (x0 + 1) % c;
        final u = l[a + p] + (l[a + q] - l[a + p]) * wx, v = l[b + p] + (l[b + q] - l[b + p]) * wx;
        out[j * n + i] += amp * (u + (v - u) * wy);
      }
    }
    total += amp;
    amp *= .55;
  }
  for (var i = 0; i < out.length; i++) {
    out[i] /= total;
  }
  return out;
}

const _fineSize = 128;
final Float32List _fine = tileNoise(_fineSize, cells: 32, seed: 5);

int _byte(double v) => v <= 0 ? 0 : v >= 255 ? 255 : v.toInt();

/// Meer: Grundfarbe, zum Ufer hin heller oder dunkler. Raster wie [CoastField.shoreDistance].
Uint8List seaPixels(CoastField coast, Float32List dist, MapLook look) {
  final w = coast.dnx, h = coast.dny, out = Uint8List(w * h * 4);
  final r = look.sea.r * 255, g = look.sea.g * 255, b = look.sea.b * 255;
  final (sr, sg, sb) = look.shore;
  final m = look.mottle.$2, big = coast.mottle, nx = coast.nx;
  // Abklingen zum offenen Meer als Tabelle.
  final fade = Float32List(256);
  for (var i = 0; i < 256; i++) {
    fade[i] = math.exp(-i / look.shoreReach);
  }
  for (var j = 0; j < h; j++) {
    for (var i = 0; i < w; i++) {
      final k = j * w + i, d = dist[k], f = d >= 255 ? 0.0 : fade[d.toInt()];
      final n = m == 0 ? 0.0 : m * (big[j * 2 * nx + i * 2] * 1.6 + _fine[(j & 127) * _fineSize + (i & 127)] * .5);
      out[k * 4] = _byte(r + sr * f + n);
      out[k * 4 + 1] = _byte(g + sg * f + n);
      out[k * 4 + 2] = _byte(b + sb * f + n);
      out[k * 4 + 3] = 255;
    }
  }
  return out;
}

/// Land mit Gelände, ein Pixel je Rasterpunkt der Küste. Wird beim Malen nur im geänderten Bereich neu berechnet.
class LandTexture {
  LandTexture(this.coast, this.look) : pixels = Uint8List(coast.nx * coast.ny * 4);
  final CoastField coast;
  final MapLook look;
  final Uint8List pixels;
  int get width => coast.nx;
  int get height => coast.ny;

  /// Bereich des Bildes, der zu den Gelände-Zellen [cells] gehört.
  GridRect areaOf(GridRect cells, TerrainGrid t) {
    const m = CoastField.margin;
    final sx = coast.width / t.cols / CoastField.step, sy = coast.height / t.rows / CoastField.step;
    return GridRect(
      cells.x0 <= 1 ? 0 : (cells.x0 * sx).floor() + m - 14,
      cells.y0 <= 1 ? 0 : (cells.y0 * sy).floor() + m - 14,
      cells.x1 >= t.cols - 1 ? width : (cells.x1 * sx).ceil() + m + 14,
      cells.y1 >= t.rows - 1 ? height : (cells.y1 * sy).ceil() + m + 14,
    ).clip(width, height);
  }

  void render(TerrainGrid? t, [GridRect? area]) {
    final r = area ?? GridRect(0, 0, width, height);
    final base = look.land, m = look.mottle.$1;
    final lr = base.r * 255, lg = base.g * 255, lb = base.b * 255;
    final layers = [
      if (t != null)
        for (final e in t.layers.entries)
          if (look.terrain[e.key] case (final c, final a) when a > 0) (e.value.cells, c.r * 255, c.g * 255, c.b * 255, a),
    ];
    final cols = t?.cols ?? 0, rows = t?.rows ?? 0;
    final kx = cols / coast.width, ky = rows / coast.height;
    final wx = coast.wobble, big = coast.mottle, w = width;
    for (var j = r.y0; j < r.y1; j++) {
      for (var i = r.x0, k = j * w + r.x0; i < r.x1; i++, k++) {
        final n1 = wx[k], n2 = big[k], fine = _fine[(j & 127) * _fineSize + (i & 127)];
        var cr = lr, cg = lg, cb = lb;
        if (layers.isNotEmpty) {
          // Ränder leicht verwackelt lesen: Wald und Wüste enden nicht wie mit dem Zirkel gezogen.
          var x = ((i - CoastField.margin) * CoastField.step + n1 * 16) * kx - .5, y = ((j - CoastField.margin) * CoastField.step + n2 * 16) * ky - .5;
          x = x < 0 ? 0 : x > cols - 1.001 ? cols - 1.001 : x;
          y = y < 0 ? 0 : y > rows - 1.001 ? rows - 1.001 : y;
          final xi = x.toInt(), yi = y.toInt(), fx = x - xi, fy = y - yi, o = yi * cols + xi;
          for (final (cells, tr, tg, tb, alpha) in layers) {
            final a = cells[o], b = cells[o + 1], c = cells[o + cols], d = cells[o + cols + 1];
            if (a | b | c | d == 0) continue;
            var v = ((a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy) / 15;
            // Mitte der weichen Zone ausfransen, Kern und Außen bleiben.
            v += v * (1 - v) * (n1 + n2 + fine * .5) * 1.5;
            v = v <= 0 ? 0 : v >= 1 ? 1 : v * v * (3 - 2 * v);
            final q = v * alpha;
            cr += (tr - cr) * q;
            cg += (tg - cg) * q;
            cb += (tb - cb) * q;
          }
        }
        final n = m == 0 ? 0.0 : m * (n2 * .9 + n1 * .5 + fine * .55);
        pixels[k * 4] = _byte(cr + n);
        pixels[k * 4 + 1] = _byte(cg + n);
        pixels[k * 4 + 2] = _byte(cb + n * .8);
        pixels[k * 4 + 3] = 255;
      }
    }
  }
}

/// Papierstruktur als durchsichtige hell/dunkle Schicht, aus einem Foto von Pergament: nur Fasern, Falten
/// und Flecken bleiben, die Grundfarbe kommt vom Stil. [rgba]: Bildpunkte, [n]: Kantenlänge.
Uint8List paperDetail(Uint8List rgba, int n) {
  final g = Float32List(n * n);
  for (var i = 0; i < g.length; i++) {
    g[i] = rgba[i * 4] * .3 + rgba[i * 4 + 1] * .5 + rgba[i * 4 + 2] * .2;
  }
  // Weichzeichnen (dreimal Mittelwert ≈ Gauß) in halber Auflösung genügt für die Grundhelligkeit.
  final h = n ~/ 2;
  var a = Float32List(h * h), b = Float32List(h * h);
  for (var j = 0; j < h; j++) {
    for (var i = 0; i < h; i++) {
      final k = j * 2 * n + i * 2;
      a[j * h + i] = (g[k] + g[k + 1] + g[k + n] + g[k + n + 1]) / 4;
    }
  }
  void pass(Float32List s, Float32List d, int radius) {
    // Zeilen glätten und gleichzeitig drehen: zweimal ergibt wieder die richtige Lage.
    final win = 2 * radius + 1;
    for (var j = 0; j < h; j++) {
      var sum = 0.0;
      for (var i = -radius; i <= radius; i++) {
        sum += s[j * h + i.clamp(0, h - 1)];
      }
      for (var i = 0; i < h; i++) {
        d[i * h + j] = sum / win;
        sum += s[j * h + math.min(h - 1, i + radius + 1)] - s[j * h + math.max(0, i - radius)];
      }
    }
  }

  for (var k = 0; k < 6; k++) {
    pass(a, b, 9);
    final t = a;
    a = b;
    b = t;
  }
  final out = Uint8List(n * n * 4);
  for (var j = 0; j < n; j++) {
    for (var i = 0; i < n; i++) {
      final k = j * n + i, d = g[k] - a[math.min(h - 1, j ~/ 2) * h + math.min(h - 1, i ~/ 2)];
      if (d < 0) {
        out[k * 4 + 3] = _byte(-d * 1.3);
      } else {
        // Vormultipliziert: Weiß mit Deckkraft v.
        final v = _byte(d * 2.4);
        out[k * 4] = out[k * 4 + 1] = out[k * 4 + 2] = out[k * 4 + 3] = v;
      }
    }
  }
  return out;
}

/// Kleine Tuschezeichen für Gelände (Dünenpunkte, Schilf, Grasbüschel, Geröll), als Strecken x1, y1, x2, y2.
class TerrainMarks {
  TerrainMarks(this.lines, this.dots);
  final Float32List lines, dots;

  static TerrainMarks of(TerrainGrid t, CoastField coast, {required bool land}) {
    final lines = <double>[], dots = <double>[];
    void line(double a, double b, double c, double d) => lines..add(a)..add(b)..add(c)..add(d);
    for (final e in t.layers.entries) {
      final cells = e.value.cells;
      final (sx, sy) = switch (e.key) {
        Terrain.forest => (0.0, 0.0),
        Terrain.grass => (36.0, 27.0),
        Terrain.desert => (13.0, 9.0),
        Terrain.snow => (40.0, 30.0),
        Terrain.swamp => (30.0, 19.0),
        Terrain.rock => (30.0, 21.0),
      };
      if (sx == 0) continue;
      final nx = (coast.width / sx).floor(), ny = (coast.height / sy).floor();
      for (var j = 0; j <= ny; j++) {
        for (var i = 0; i <= nx; i++) {
          // Fester Zufall je Stelle: Beim Weitermalen springen vorhandene Zeichen nicht.
          var h = (i * 374761393 + j * 668265263 + e.key.index * 9176131) & 0x7FFFFFFF;
          h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF;
          final a = (h & 1023) / 1023, b = ((h >> 10) & 1023) / 1023, c = ((h >> 20) & 1023) / 1023;
          final x = (i + (j.isOdd ? .5 : 0) + (a - .5) * .8) * sx, y = (j + (b - .5) * .8) * sy;
          if (x < 0 || y < 0 || x >= coast.width || y >= coast.height) continue;
          final v = cells[(y / coast.height * t.rows).floor().clamp(0, t.rows - 1) * t.cols + (x / coast.width * t.cols).floor().clamp(0, t.cols - 1)];
          if (v < 9 || (land && !(coast.isLand(x - 9, y) && coast.isLand(x + 9, y) && coast.isLand(x, y - 9)))) continue;
          switch (e.key) {
            case Terrain.desert:
              if (c < .72) dots..add(x)..add(y);
            case Terrain.grass:
              line(x - 3, y, x - 4.5, y - 5);
              line(x, y, x, y - 7);
              line(x + 3, y, x + 4.5, y - 5);
            case Terrain.snow:
              if (c < .5) {
                line(x - 5, y, x - 1, y - 2);
                line(x - 1, y - 2, x + 5, y);
              } else {
                dots..add(x)..add(y);
              }
            case Terrain.swamp:
              line(x - 9, y, x + 9, y);
              line(x - 3, y - 2, x - 4.5, y - 8);
              line(x, y - 2, x, y - 10);
              line(x + 3, y - 2, x + 4.5, y - 8);
              if (c > .5) line(x + 3, y + 4, x + 12, y + 4);
            case Terrain.rock:
              line(x - 6, y + 2, x - 2, y - 4);
              line(x - 2, y - 4, x + 3, y - 1);
              line(x + 3, y - 1, x + 6, y + 3);
            case Terrain.forest:
              break;
          }
        }
      }
    }
    return TerrainMarks(Float32List.fromList(lines), Float32List.fromList(dots));
  }
}

/// Weicher Rand eines Reichs: Deckkraft je Rasterpunkt, am stärksten an der Grenze. Reicht über die Grenze
/// hinaus, abgeschnitten wird beim Zeichnen.
class RealmGlow {
  RealmGlow(this.x0, this.y0, this.w, this.h, this.pixels);

  /// Lage im Raster des Uferabstands.
  final int x0, y0, w, h;
  final Uint8List pixels;

  static RealmGlow? of(List<double> outline, CoastField coast, {required bool clipLand, required int color, required double alpha}) {
    const m = CoastField.margin / 2, s = CoastField.dstep;
    final n = outline.length ~/ 2;
    if (n < 3) return null;
    var l = 1e9, t = 1e9, r = -1e9, b = -1e9;
    for (var i = 0; i < n; i++) {
      l = math.min(l, outline[2 * i]);
      r = math.max(r, outline[2 * i]);
      t = math.min(t, outline[2 * i + 1]);
      b = math.max(b, outline[2 * i + 1]);
    }
    final box = GridRect((l / s + m).floor() - 3, (t / s + m).floor() - 3, (r / s + m).ceil() + 4, (b / s + m).ceil() + 4).clip(coast.dnx, coast.dny);
    if (box.isEmpty) return null;
    final w = box.x1 - box.x0, h = box.y1 - box.y0, inside = Uint8List(w * h);
    final cuts = <double>[];
    for (var j = 0; j < h; j++) {
      // Zeile mit der Fläche schneiden.
      final y = (j + box.y0 - m) * s + .01;
      cuts.clear();
      for (var i = 0, p = n - 1; i < n; p = i++) {
        final ay = outline[2 * i + 1], by = outline[2 * p + 1];
        if ((ay > y) == (by > y)) continue;
        cuts.add(outline[2 * i] + (y - ay) / (by - ay) * (outline[2 * p] - outline[2 * i]));
      }
      cuts.sort();
      for (var c = 0; c + 1 < cuts.length; c += 2) {
        final a = math.max(0, (cuts[c] / s + m).ceil() - box.x0), z = math.min(w - 1, (cuts[c + 1] / s + m).floor() - box.x0);
        for (var i = a; i <= z; i++) {
          if (!clipLand || coast.field[(j + box.y0) * 2 * coast.nx + (i + box.x0) * 2] > .5) inside[j * w + i] = 1;
        }
      }
    }
    final d1 = Float32List(w * h), d2 = Float32List(w * h);
    for (var i = 0; i < d1.length; i++) {
      d1[i] = inside[i] == 1 ? 1e9 : 0;
      d2[i] = inside[i] == 1 ? 0 : 1e9;
    }
    distanceTransform(d1, w, h);
    distanceTransform(d2, w, h);
    final out = Uint8List(w * h * 4), k = alpha / .3;
    final cr = (color >> 16) & 255, cg = (color >> 8) & 255, cb = color & 255;
    for (var i = 0; i < d1.length; i++) {
      final d = math.max(0.0, math.sqrt(math.max(d1[i], d2[i])) - .5) * s;
      final a = math.min(1.0, (.1 + .42 * math.exp(-d / 13)) * k);
      out[i * 4] = (cr * a).toInt();
      out[i * 4 + 1] = (cg * a).toInt();
      out[i * 4 + 2] = (cb * a).toInt();
      out[i * 4 + 3] = (255 * a).toInt();
    }
    return RealmGlow(box.x0, box.y0, w, h, out);
  }
}
