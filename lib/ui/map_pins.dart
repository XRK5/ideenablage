import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../map_assets.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Bilder, die auf die Karte gezeichnet werden (Bilder in Pins, eigene Stempel). Lädt beim ersten Gebrauch
/// im Hintergrund und meldet sich, wenn etwas dazugekommen ist.
class MapImages {
  MapImages(this._ready);
  final void Function() _ready;
  final Map<String, ui.Image?> _all = {};
  int _loading = 0;
  bool _gone = false;
  final List<Completer<void>> _waiting = [];

  ui.Image? asset(String path) => _get('a:$path', 128, () async => (await rootBundle.load(path)).buffer.asUint8List());

  /// [side]: längste Kante, mit der das Bild höchstens im Arbeitsspeicher liegt.
  ui.Image? file(String path, {int side = 1024}) => _get('f$side:$path', side, () => File(path).readAsBytes());

  ui.Image? _get(String key, int side, Future<Uint8List> Function() read) {
    if (_all.containsKey(key)) return _all[key];
    _all[key] = null;
    _loading++;
    unawaited(() async {
      try {
        final buffer = await ui.ImmutableBuffer.fromUint8List(await read());
        final codec = await ui.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: (w, h) {
            final k = side / math.max(w, h);
            return k >= 1 ? const ui.TargetImageSize() : ui.TargetImageSize(width: math.max(1, (w * k).round()), height: math.max(1, (h * k).round()));
          },
        );
        final img = (await codec.getNextFrame()).image;
        codec.dispose();
        _gone ? img.dispose() : _all[key] = img;
      } catch (_) {
        // Datei fehlt oder ist kein Bild: Platz bleibt leer.
      }
      _loading--;
      if (_gone) return;
      _ready();
      if (_loading == 0) {
        for (final c in _waiting) {
          c.complete();
        }
        _waiting.clear();
      }
    }());
    return null;
  }

  /// Datei wurde ersetzt.
  void forget(String path) => _all.removeWhere((k, v) {
    if (!k.endsWith(':$path')) return false;
    v?.dispose();
    return true;
  });

  Future<void> settled() {
    if (_loading == 0) return Future.value();
    final c = Completer<void>();
    _waiting.add(c);
    return c.future;
  }

  void dispose() {
    _gone = true;
    for (final i in _all.values) {
      i?.dispose();
    }
    _all.clear();
    for (final c in _waiting) {
      c.complete();
    }
  }
}

/// Was ein Pin zeigt: Name, Farbe des Typs und Bild, Symbol oder Zeichen.
class PinInfo {
  const PinInfo({required this.label, required this.color, this.symbol, this.portrait, this.letters, this.icon = Icons.place, this.detail = false});
  final String label;
  final Color color;
  final MapSymbol? symbol;
  final String? portrait, letters;
  final IconData icon;

  /// Führt zusätzlich auf eine Detailkarte.
  final bool detail;

  static PinInfo of(AppStore store, MapPin pin, Color accent) {
    final found = pin.entryId == null ? null : store.entry(pin.entryId!);
    final e = found == null || found.deleted ? null : found;
    final target = pin.mapId == null ? null : store.map(pin.mapId);
    final t = e == null ? null : store.typeOf(e);
    final img = e == null ? null : portraitOf(store, e);
    return PinInfo(
      label: e != null ? e.title : (target?.name ?? pin.label),
      color: t == null ? accent : Color(t.color),
      symbol: symbolById(pin.symbol) ?? symbolById(e?.symbol),
      portrait: img == null || pin.symbol != null ? null : store.filePath(e!, img),
      letters: e == null || t?.id == 'ort' || e.title.trim().isEmpty ? null : initialsOf(e.title),
      icon: target != null && e == null ? Icons.map_outlined : Icons.place,
      detail: e != null && target != null,
    );
  }

  static const size = 34.0;
  static const _dark = Color(0xFF141318);

  static final _symbolPaint = Paint()
    ..filterQuality = FilterQuality.medium
    ..colorFilter = const ColorFilter.mode(_dark, BlendMode.srcIn);

  /// Zeichnet den Pin, die Spitze (Mitte unten am Kreis) liegt bei [at].
  void paint(Canvas c, Offset at, Palette p, MapImages images, {bool showName = true, bool selected = false}) {
    const r = size / 2;
    final m = at - const Offset(0, r);
    c.drawCircle(
      m + const Offset(0, 1),
      r,
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
    );
    c.drawCircle(m, r, Paint()..color = color);
    if (selected) {
      c.drawCircle(m, r + 2, Paint()..style = PaintingStyle.stroke..strokeWidth = 5..color = Colors.white);
      c.drawCircle(m, r + 2, Paint()..style = PaintingStyle.stroke..strokeWidth = 2.5..color = p.accent);
    }
    final face = portrait == null ? null : images.file(portrait!, side: 256);
    if (face != null) {
      c.save();
      c.clipPath(Path()..addOval(Rect.fromCircle(center: m, radius: r - 2)));
      final s = math.min(face.width, face.height).toDouble();
      c.drawImageRect(
        face,
        Rect.fromCenter(center: Offset(face.width / 2, face.height / 2), width: s, height: s),
        Rect.fromCircle(center: m, radius: r - 2),
        Paint()..filterQuality = FilterQuality.medium,
      );
      c.restore();
    } else if (symbol != null) {
      final img = images.asset(symbol!.asset);
      if (img != null) {
        c.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), Rect.fromCenter(center: m, width: size - 12, height: size - 12), _symbolPaint);
      }
    } else if (letters != null) {
      _text(letters!, 12.5, FontWeight.w700, _dark, (t) => t.paint(c, m - Offset(t.width / 2, t.height / 2)));
    } else {
      _icon(c, icon, 19, _dark, m);
    }
    if (!showName || label.trim().isEmpty) return;
    _text(label, 12, FontWeight.w600, p.ink, maxWidth: 140, (t) {
      final w = t.width + 12 + (detail ? 15 : 0);
      final box = Rect.fromLTWH(at.dx - w / 2, at.dy + 2, w, t.height + 2);
      c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(6)), Paint()..color = p.ground.withValues(alpha: .9));
      t.paint(c, box.topLeft + const Offset(6, 1));
      if (detail) _icon(c, Icons.map_outlined, 12, p.muted, Offset(box.right - 12, box.center.dy));
    });
  }

  /// Schriftart der App, von der Kartenfläche gesetzt (auf der Leinwand gibt es kein Theme).
  static TextStyle font = const TextStyle();

  static void _text(String s, double size, FontWeight weight, Color color, void Function(TextPainter t) use, {double maxWidth = 200}) {
    final t = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: font.fontFamily, fontFamilyFallback: font.fontFamilyFallback, fontSize: size, fontWeight: weight, color: color)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    use(t);
    t.dispose();
  }

  static void _icon(Canvas c, IconData i, double size, Color color, Offset mid) {
    final t = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(i.codePoint),
        style: TextStyle(fontFamily: i.fontFamily, package: i.fontPackage, fontSize: size, color: color, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(c, mid - Offset(t.width / 2, t.height / 2));
    t.dispose();
  }
}

/// Zahl in der Schreibweise der App-Sprache.
String mapNumber(double v) {
  final r = (v * 1000).roundToDouble() / 1000;
  final s = r == r.roundToDouble() ? '${r.round()}' : '$r';
  return I18n.lang == 'de' ? s.replaceAll('.', ',') : s;
}
