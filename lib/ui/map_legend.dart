import 'dart:math' as math;
import 'dart:ui' show Canvas, Color, Offset, Paint, PaintingStyle, Path, RRect, Radius, Rect, Size, StrokeCap;

import 'package:flutter/painting.dart' show TextDirection, TextPainter, TextSpan, TextStyle;

import '../i18n.dart';
import '../map_doc.dart';
import 'map_look.dart';
import 'map_pins.dart' show mapNumber;
import 'map_scene.dart' show LineArt;
import 'map_text.dart' show mapPlainFont;

String lineKindName(LineKind k) => switch (k) {
  LineKind.river => tr('Fluss'),
  LineKind.road => tr('Straße'),
  LineKind.trade => tr('Handelsweg'),
  LineKind.border => tr('Grenze'),
};

/// Legende (welche Linie was ist) und Maßstab, gesetzt und zum Zeichnen bereit. Alles in Karten-Einheiten.
class MapLegendArt {
  MapLegendArt._(this.look);
  final MapLook look;

  /// Kasten der Legende und Fläche des Maßstabs; null = nicht gezeigt.
  Rect? box, bar;
  final List<(LineKind, Offset, TextPainter)> _rows = [];
  final List<(Offset, TextPainter)> _numbers = [];
  double _seg = 0;

  static const _font = 24.0, _row = 38.0, _sample = 55.0, _margin = 36.0;

  /// Runde Zahl für ein Teilstück des Maßstabs, sodass es auf der Karte etwa [target] Einheiten lang ist.
  static double niceStep(double perUnit, {double target = 88}) {
    final want = perUnit * target, base = math.pow(10, (math.log(want) / math.ln10).floor()).toDouble();
    var best = base;
    for (final f in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if ((math.log(base * f / want)).abs() < (math.log(best / want)).abs()) best = base * f;
    }
    return best;
  }

  static MapLegendArt of(MapLegend l, Set<LineKind> kinds, MapLook look, Size size) {
    final a = MapLegendArt._(look);
    TextPainter text(String s) => TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: mapPlainFont, fontSize: _font, color: look.ink)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    if (l.legend && kinds.isNotEmpty) {
      final rows = [for (final k in LineKind.values) if (kinds.contains(k)) (k, text(lineKindName(k)))];
      final cols = rows.length > 2 ? 2 : 1, per = (rows.length / cols).ceil();
      final widths = [
        for (var c = 0; c < cols; c++)
          [for (final (_, t) in rows.skip(c * per).take(per)) t.width].fold(0.0, math.max) + _sample + 17,
      ];
      final w = widths.fold(0.0, (s, x) => s + x) + (cols - 1) * 26 + 36, h = per * _row + 20;
      final at = l.box ?? Offset(size.width - w - _margin, size.height - h - _margin);
      final box = a.box = _inside(at & Size(w, h), size);
      var x = box.left + 18;
      for (var c = 0; c < cols; c++) {
        for (var r = 0; r < per && c * per + r < rows.length; r++) {
          a._rows.add((rows[c * per + r].$1, Offset(x, box.top + 10 + (r + .5) * _row), rows[c * per + r].$2));
        }
        x += widths[c] + 26;
      }
    }
    if (l.scale) {
      final per = l.width / mapUnits, step = niceStep(per);
      a._seg = step / per;
      final unit = l.unit.trim();
      final marks = [(0, text('0')), (2, text(mapNumber(step * 2))), (3, text('${mapNumber(step * 3)}${unit.isEmpty ? '' : ' $unit'}'))];
      final last = marks.last.$2, wide = a._seg * 3 + math.max(12, last.width - text(mapNumber(step * 3)).width / 2);
      final at = l.bar ?? Offset(_margin + 12, size.height - 62 - _margin);
      final bar = a.bar = _inside(Rect.fromLTWH(at.dx, at.dy, wide, 48), size);
      for (final (i, t) in marks) {
        final half = i == 3 ? text(mapNumber(step * 3)).width / 2 : t.width / 2;
        a._numbers.add((Offset(bar.left + i * a._seg - half, bar.top), t));
      }
    }
    return a;
  }

  static Rect _inside(Rect r, Size s) => r.shift(
    Offset(
      r.right > s.width ? math.max(-r.left, s.width - r.right) : math.max(0, -r.left),
      r.bottom > s.height ? math.max(-r.top, s.height - r.bottom) : math.max(0, -r.top),
    ),
  );

  void paint(Canvas c) {
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..color = look.ink;
    final box = this.box;
    if (box != null) {
      final r = RRect.fromRectAndRadius(box, const Radius.circular(7));
      c.drawRRect(r, Paint()..color = look.box.withValues(alpha: .92));
      c.drawRRect(r, ink);
      for (final (kind, at, name) in _rows) {
        paintLineSample(c, kind, at, at + const Offset(_sample, 0), look);
        name.paint(c, at + Offset(_sample + 17, -name.height / 2));
      }
    }
    final bar = this.bar;
    if (bar != null) {
      final y = bar.top + 40, x = bar.left, w = _seg * 3;
      final halo = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 8
        ..color = look.halo.withValues(alpha: .55);
      c.drawLine(Offset(x, y + 2), Offset(x + w, y + 2), halo);
      c.drawPath(
        Path()
          ..moveTo(x, y)
          ..lineTo(x + w, y)
          ..moveTo(x, y - 9)
          ..lineTo(x, y + 9)
          ..moveTo(x + w, y - 9)
          ..lineTo(x + w, y + 9)
          ..moveTo(x + _seg, y - 6)
          ..lineTo(x + _seg, y + 6)
          ..moveTo(x + _seg * 2, y - 6)
          ..lineTo(x + _seg * 2, y + 6),
        ink,
      );
      final fill = Paint()..color = look.ink;
      c.drawRect(Rect.fromLTWH(x, y, _seg, 7), fill);
      c.drawRect(Rect.fromLTWH(x + _seg * 2, y, _seg, 7), fill);
      for (final (at, t) in _numbers) {
        t.paint(c, at);
      }
    }
  }

  /// Kurzes Stück einer Linie, wie es in der Legende und auf den Knöpfen steht.
  static void paintLineSample(Canvas c, LineKind k, Offset a, Offset b, MapLook look) {
    Paint s(Color color, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = color;
    switch (k) {
      case LineKind.river:
        c.drawLine(a, b, s(look.riverEdge, 10.5));
        c.drawLine(a, b, s(look.river, 6));
      case LineKind.road:
        c.drawLine(a, b, s(look.roadEdge, 9.5));
        c.drawLine(a, b, s(look.road, 5.2));
      case LineKind.trade:
        c.drawPath(LineArt.dash([a + const Offset(3, 0), b], const [.01, 11]), s(look.roadEdge, 4.4)..strokeCap = StrokeCap.round);
      case LineKind.border:
        c.drawPath(LineArt.dash([a, b], const [15, 8, 3, 8]), s(look.border, 3.8)..strokeCap = StrokeCap.round);
    }
  }
}
