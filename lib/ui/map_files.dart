import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../i18n.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'map_editor.dart';
import 'map_stage.dart' show paintMapPins;
import 'theme.dart';

// Dateien rund um eine Landkarte: Export als PNG oder PDF und eigene Bilder als Stempel.

/// Längste Seite des Exports in Pixeln. 4096 ist die Grenze älterer Handys.
const exportSide = 4000;

/// Die ganze Karte so, wie sie zu sehen ist (ausgeblendete Ebenen fehlen), ohne Markierungen.
Future<ui.Image> renderMap(MapEditor ed, {int side = exportSide}) async {
  ed.prepareScene();
  await ed.scene.settled();
  final size = ed.size, k = side / size.longestSide;
  // Bilder von Pins und eigenen Stempeln außerhalb des gezeigten Ausschnitts werden erst beim Zeichnen
  // geladen: einmal zur Probe, dann richtig.
  _record(ed, k).dispose();
  await ed.images.settled();
  final pic = _record(ed, k);
  try {
    return await pic.toImage((size.width * k).round(), (size.height * k).round());
  } finally {
    pic.dispose();
  }
}

ui.Picture _record(MapEditor ed, double k) {
  final sheet = Offset.zero & ed.size, rec = ui.PictureRecorder(), c = Canvas(rec);
  c.scale(k);
  c.clipRect(sheet);
  ed.scene.paintGround(c);
  for (final l in ed.map.layers.order.reversed) {
    if (!ed.map.layers.visible(l)) continue;
    c.save();
    if (l == MapLayer.pins) {
      c.scale(1 / k);
      paintMapPins(c, ed, Palette.light, scale: k);
    } else {
      ed.scene.paintLayer(c, l, sheet, px: k, vector: true, own: (f) => ed.images.file(ed.stampFile(f)));
    }
    c.restore();
  }
  return rec.endRecording();
}

Future<void> exportMap(BuildContext context, MapEditor ed, {required bool pdf}) async {
  if (ed.size.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context), nav = Navigator.of(context, rootNavigator: true);
  void say(String t) => messenger.showSnackBar(SnackBar(content: Text(t)));
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: Text(tr('Karte wird vorbereitet …'))),
        ],
      ),
    ),
  );
  Uint8List? bytes;
  try {
    final img = await renderMap(ed);
    try {
      if (pdf) {
        final (w, h) = (img.width, img.height);
        final raw = (await img.toByteData())!.buffer.asUint8List();
        bytes = await Isolate.run(() => mapPdf(raw, w, h));
      } else {
        bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      }
    } finally {
      img.dispose();
    }
  } catch (e) {
    say(tr('Hat nicht geklappt: {e}', {'e': '$e'}));
  } finally {
    nav.pop();
  }
  if (bytes == null) return;
  final name = ed.map.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
  final saved = await FilePicker.saveFile(
    fileName: '${name.isEmpty ? tr('Karte') : name}.${pdf ? 'pdf' : 'png'}',
    bytes: bytes,
    mimeType: pdf ? 'application/pdf' : 'image/png',
  );
  if (saved != null) say(tr('Karte gespeichert.'));
}

/// PDF mit der Karte auf einer A4-Seite (quer oder hoch, je nach Karte), 8 mm Rand.
/// [rgba]: Pixel mit vier Bytes, deckend.
Uint8List mapPdf(Uint8List rgba, int w, int h) {
  // Zeilen wie im PNG als Unterschied zum linken Nachbarn ablegen, das packt deutlich kleiner.
  final rows = Uint8List((w * 3 + 1) * h);
  var o = 0, i = 0;
  for (var y = 0; y < h; y++) {
    rows[o++] = 1;
    var r = 0, g = 0, b = 0;
    for (var x = 0; x < w; x++, i += 4) {
      final nr = rgba[i], ng = rgba[i + 1], nb = rgba[i + 2];
      rows[o++] = nr - r;
      rows[o++] = ng - g;
      rows[o++] = nb - b;
      r = nr;
      g = ng;
      b = nb;
    }
  }
  final data = ZLibCodec(level: 6).encode(rows);
  final wide = w >= h, pw = wide ? 841.89 : 595.28, ph = wide ? 595.28 : 841.89;
  const edge = 22.7;
  final k = math.min((pw - edge * 2) / w, (ph - edge * 2) / h);
  String n(double v) => v.toStringAsFixed(2);
  final draw = 'q ${n(w * k)} 0 0 ${n(h * k)} ${n((pw - w * k) / 2)} ${n((ph - h * k) / 2)} cm /K Do Q';

  final out = BytesBuilder(copy: false), at = <int>[];
  void put(String s) => out.add(latin1.encode(s));
  void object(String s) {
    at.add(out.length);
    put('${at.length} 0 obj\n$s');
  }

  put('%PDF-1.5\n%\xE2\xE3\xCF\xD3\n');
  object('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  object('<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n');
  object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${n(pw)} ${n(ph)}] /Contents 4 0 R /Resources << /XObject << /K 5 0 R >> >> >>\nendobj\n');
  object('<< /Length ${draw.length} >>\nstream\n$draw\nendstream\nendobj\n');
  object(
    '<< /Type /XObject /Subtype /Image /Width $w /Height $h /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
    '/DecodeParms << /Predictor 15 /Colors 3 /BitsPerComponent 8 /Columns $w >> /Length ${data.length} >>\nstream\n',
  );
  out.add(data);
  put('\nendstream\nendobj\n');
  final xref = out.length;
  put('xref\n0 ${at.length + 1}\n0000000000 65535 f \n');
  for (final v in at) {
    put('${'$v'.padLeft(10, '0')} 00000 n \n');
  }
  put('trailer\n<< /Size ${at.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return out.takeBytes();
}

// ---- Eigene Bilder als Stempel ----

const _stampFiles = 'stempel-';
const _stampSide = 1024;

/// Legt ein eigenes Bild in den Ordner der Karte und gibt den Namen für [MapStamp.asset] zurück.
/// Bilder über 1024 Pixel werden verkleinert, damit der Abgleich klein bleibt.
Future<String> importStamp(MapEditor ed, String name, Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final desc = await ui.ImageDescriptor.encoded(buffer);
  var ext = p.extension(name).toLowerCase(), data = bytes;
  try {
    final k = math.min(1.0, _stampSide / math.max(desc.width, desc.height));
    if (k < 1 || !const {'.png', '.jpg', '.jpeg', '.webp'}.contains(ext)) {
      final codec = await desc.instantiateCodec(targetWidth: math.max(1, (desc.width * k).round()), targetHeight: math.max(1, (desc.height * k).round()));
      final img = (await codec.getNextFrame()).image;
      data = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      ext = '.png';
      img.dispose();
      codec.dispose();
    }
  } finally {
    desc.dispose();
    buffer.dispose();
  }
  final file = '$_stampFiles${ed.store.newId().split('-').first}$ext';
  await Directory(ed.dir).create(recursive: true);
  await File(ed.stampFile(file)).writeAsBytes(data);
  return '${MapStamp.ownPrefix}$file';
}

/// Stempelbilder löschen, die auf der gespeicherten Karte nicht mehr vorkommen.
Future<void> tidyStampFiles(AppStore store, String mapId) async {
  final m = store.map(mapId), dir = Directory(p.join(store.root.path, 'maps', mapId));
  if (m == null || store.isMapDirty(mapId) || !await dir.exists()) return;
  final clip = MapSettings.now.clipMap == mapId ? MapSettings.now.clip : const <MapItem>[];
  final used = {
    for (final x in [...m.stamps, ...clip.whereType<MapStamp>()]) ?x.ownImage,
  };
  await for (final f in dir.list()) {
    final name = p.basename(f.path);
    if (f is! File || !name.startsWith(_stampFiles) || used.contains(name)) continue;
    try {
      await f.delete();
    } on FileSystemException {
      // Gerade in Benutzung (Windows): beim nächsten Mal.
    }
  }
}

/// Neuer Rahmen mit anderem Seitenverhältnis ([k] = neue durch alte Höhe): Linien, Reiche und Schrift
/// behalten ihren Platz im Rahmen, wie Pins, Stempel und Land von selbst.
void stretchContent(WorldMap m, double k) {
  Offset f(Offset o) => Offset(o.dx, o.dy * k);
  m
    ..lines = [for (final l in m.lines) l.clone()..points = l.points.map(f).toList()]
    ..realms = [for (final r in m.realms) r.clone()..points = r.points.map(f).toList()]
    ..texts = [for (final t in m.texts) t.clone()..y = t.y * k];
}
