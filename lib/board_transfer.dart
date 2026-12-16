import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'app_info.dart';
import 'backup.dart' show safeZipTarget;
import 'i18n.dart';
import 'storyboard_model.dart';

/// Ein einzelnes Storyboard als Datei zum Einlesen auf einem anderen Gerät.
///
/// Aufbau (ZIP, Endung `.ideenboard`): `board.json` mit dem Board, den benutzten Kategorien und der
/// App-Version, dazu `entries/<id>/…` für jede Idee auf dem Board (Text und Dateiablage).
const boardFileExtension = 'ideenboard';
const _manifest = 'board.json';
const _kind = 'ideenablage-board';

class BoardTransferException implements Exception {
  BoardTransferException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Packt das Board [board] samt Ideen (Ordner unter [rootPath]/entries) in [zipPath].
/// [categories]: Kategorien der Ideen als JSON (damit sie auf dem anderen Gerät wieder passen).
Future<int> exportBoard(String rootPath, Board board, List<Map<String, dynamic>> categories, String zipPath) {
  final json = board.toJson();
  final ids = {for (final c in board.cards) if (c.kind == CardKind.idea && c.entryId != null) c.entryId!};
  return Isolate.run(() async {
    final tmp = '$zipPath.tmp';
    final enc = ZipFileEncoder()..create(tmp);
    var ideas = 0;
    try {
      enc.addArchiveFile(ArchiveFile.string(
        _manifest,
        const JsonEncoder.withIndent('  ').convert({
          'kind': _kind,
          'version': 1,
          'appVersion': appVersion,
          'createdAt': DateTime.now().toIso8601String(),
          'board': json,
          'categories': categories,
        }),
      ));
      for (final id in ids) {
        final dir = Directory(p.join(rootPath, 'entries', id));
        if (!await File(p.join(dir.path, 'entry.json')).exists()) continue;
        ideas++;
        await for (final f in dir.list(recursive: true, followLinks: false)) {
          if (f is! File || f.path.endsWith('.tmp')) continue;
          final rel = p.posix.joinAll(['entries', id, ...p.split(p.relative(f.path, from: dir.path))]);
          await enc.addFile(f, rel);
        }
      }
    } finally {
      await enc.close();
    }
    await File(tmp).rename(zipPath);
    return ideas;
  });
}

/// Inhalt einer Board-Datei, entpackt in [dir].
class BoardPackage {
  BoardPackage(this.dir, this.board, this.categories, this.entryIds);
  final Directory dir;
  final Board board;
  final List<Map<String, dynamic>> categories;

  /// Ideen, deren Ordner im Paket liegt (`entries/<id>`).
  final List<String> entryIds;
}

/// Entpackt die Board-Datei [zipPath] nach [dir] und prüft sie.
Future<BoardPackage> readBoardPackage(String zipPath, Directory dir) async {
  final noFile = tr('Die Datei ist kein Storyboard der Ideenablage.');
  final raw = await Isolate.run(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final input = InputFileStream(zipPath);
    try {
      final Archive archive;
      try {
        archive = ZipDecoder().decodeStream(input);
      } catch (_) {
        return null;
      }
      String? manifest;
      for (final f in archive) {
        if (!f.isFile) continue;
        if (f.name == _manifest) {
          manifest = utf8.decode(f.content);
          continue;
        }
        final target = safeZipTarget(dir.path, f.name);
        if (target == null || !f.name.startsWith('entries/')) continue;
        await Directory(p.dirname(target)).create(recursive: true);
        final out = OutputFileStream(target);
        try {
          f.writeContent(out);
        } finally {
          await out.close();
        }
      }
      return manifest;
    } finally {
      input.closeSync();
    }
  });
  if (raw == null) throw BoardTransferException(noFile);
  final Map<String, dynamic> j;
  try {
    j = jsonDecode(raw) as Map<String, dynamic>;
  } catch (_) {
    throw BoardTransferException(noFile);
  }
  if (j['kind'] != _kind || j['board'] is! Map<String, dynamic>) throw BoardTransferException(noFile);
  final board = Board.fromJson(j['board'] as Map<String, dynamic>);
  final cats = [for (final c in (j['categories'] as List? ?? const [])) if (c is Map<String, dynamic>) c];
  final entriesDir = Directory(p.join(dir.path, 'entries'));
  final ids = <String>[];
  if (await entriesDir.exists()) {
    await for (final d in entriesDir.list()) {
      if (d is Directory && await File(p.join(d.path, 'entry.json')).exists()) ids.add(p.basename(d.path));
    }
  }
  return BoardPackage(dir, board, cats, ids);
}
