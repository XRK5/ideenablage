import 'dart:math' as math;
import 'dart:ui' show Canvas, Color, FontStyle, Offset, Paint, PaintingStyle, Rect, StrokeJoin, TextBaseline;

import 'package:flutter/painting.dart' show TextDirection, TextPainter, TextSpan, TextStyle;
import 'package:flutter/widgets.dart' show StringCharacters;

import '../map_doc.dart';

/// Alte Kartenschrift (Kapitälchen für Namen, normal für Legende und Maßstab).
const mapNameFont = 'IM Fell English SC', mapPlainFont = 'IM Fell English';

/// Gesetzte Schrift auf der Karte: gerade in einem Stück, gebogen Buchstabe für Buchstabe auf einem Kreisbogen.
/// Alles in Karten-Einheiten rund um die Mitte der Schrift.
class MapTextArt {
  MapTextArt._(this.text, this._runs, this.length, this.radius);
  final MapText text;
  final List<(TextPainter halo, TextPainter fill, double s)> _runs;

  /// Länge der Schrift entlang der Grundlinie.
  final double length;

  /// Radius des Bogens, 0 = gerade.
  final double radius;

  /// Grundlinie unter der Mitte der Schrift, als Anteil der Größe.
  static const _base = .3;

  /// Schrift ohne Inhalt zeigt eine Lücke zum Anfassen.
  static MapTextArt layout(MapText t, {required Color ink, required Color halo}) {
    final size = t.size, content = t.text.isEmpty ? ' ' : t.text;
    TextPainter painter(String s, {required bool edge, double spacing = 0}) => TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: mapNameFont,
          fontSize: size,
          letterSpacing: spacing,
          fontStyle: t.kind == TextKind.sea ? FontStyle.italic : FontStyle.normal,
          foreground: edge
              ? (Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = size * .24
                  ..strokeJoin = StrokeJoin.round
                  ..color = halo)
              : (Paint()..color = ink),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    if (t.bend.abs() < .5) {
      // Der Abstand hinter dem letzten Buchstaben zählt nicht zur Länge.
      final a = painter(content, edge: true, spacing: t.spacing), b = painter(content, edge: false, spacing: t.spacing);
      return MapTextArt._(t, [(a, b, 0)], math.max(1, a.width - t.spacing), 0);
    }
    final parts = content.characters.toList(), runs = <(TextPainter, TextPainter, double)>[];
    var s = 0.0;
    for (final g in parts) {
      final a = painter(g, edge: true), b = painter(g, edge: false);
      runs.add((a, b, s + a.width / 2));
      s += a.width + t.spacing;
    }
    final length = math.max(1.0, s - t.spacing);
    return MapTextArt._(
      t,
      [for (final (a, b, at) in runs) (a, b, at - length / 2)],
      length,
      length / (t.bend * math.pi / 180),
    );
  }

  /// Stelle auf der Grundlinie, [s] von der Mitte aus gemessen, und Richtung dort (Bogenmaß).
  (Offset, double) at(double s, {double below = 0}) {
    final y = text.size * _base + below;
    if (radius == 0) return (Offset(s, y), 0);
    final a = s / radius;
    // Kreis berührt die Grundlinie in der Mitte.
    final r = radius - below;
    return (Offset(r * math.sin(a), text.size * _base + radius - r * math.cos(a)), a);
  }

  /// Linie unter der Schrift (zum Anzeigen und Anfassen), in Karten-Koordinaten.
  List<Offset> curve({double below = 0, int steps = 24}) => [
    for (var i = 0; i <= steps; i++) toMap(at(length * (i / steps - .5), below: below).$1),
  ];

  double get _turn => text.angle * math.pi / 180;
  Offset toMap(Offset p) {
    final c = math.cos(_turn), s = math.sin(_turn);
    return Offset(text.x + p.dx * c - p.dy * s, text.y + p.dx * s + p.dy * c);
  }

  Offset fromMap(Offset p) {
    final c = math.cos(-_turn), s = math.sin(-_turn), d = p - Offset(text.x, text.y);
    return Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c);
  }

  late final Rect bounds = () {
    final ps = [...curve(below: text.size * .35, steps: 12), ...curve(below: -text.size * .95, steps: 12)];
    return boundsOf(ps).inflate(text.size * .1);
  }();

  /// Trifft [p] (Karten-Koordinaten) die Schrift?
  bool hit(Offset p, double slack) {
    final q = fromMap(p), up = text.size * .8 + slack, down = text.size * .3 + slack, base = text.size * _base;
    if (radius == 0) return q.dx.abs() <= length / 2 + slack && q.dy <= base + down && q.dy >= base - up;
    final c = Offset(0, base + radius), d = q - c, r = d.distance;
    final s = math.atan2(d.dx * radius.sign, -d.dy * radius.sign) * radius;
    final h = (r - radius.abs()) * radius.sign;
    return s.abs() <= length / 2 + slack && h <= up && h >= -down;
  }

  void paint(Canvas c) {
    c.save();
    c.translate(text.x, text.y);
    if (text.angle != 0) c.rotate(_turn);
    for (final edge in [true, false]) {
      for (final (a, b, s) in _runs) {
        final p = edge ? a : b;
        final up = p.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        if (radius == 0) {
          p.paint(c, Offset(-length / 2, text.size * _base - up));
        } else {
          final (at_, turn) = at(s);
          c.save();
          c.translate(at_.dx, at_.dy);
          c.rotate(turn);
          p.paint(c, Offset(-p.width / 2, -up));
          c.restore();
        }
      }
    }
    c.restore();
  }

  void dispose() {
    for (final (a, b, _) in _runs) {
      a.dispose();
      b.dispose();
    }
  }
}
