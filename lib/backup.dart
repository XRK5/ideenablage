import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'app_info.dart';
import 'i18n.dart';

/// Name der Beschreibungsdatei in jedem Backup.
const backupManifestName = 'ideenablage-backup.json';

/// Was in einem Backup steckt (steht in [backupManifestName]).
class BackupInfo {
  BackupInfo({
    required this.createdAt,
    required this.appVersion,
    required this.format,
    required this.ideas,
    required this.files,
    this.reason,
    this.path,
  });

  final DateTime createdAt;
  final String appVersion;
  final int format;
  final int ideas;
  final int files;

  /// Warum das Backup angelegt wurde (nur bei automatischen Backups), z. B. „Update auf 1.10.0“.
  final String? reason;

  /// Wo die ZIP-Datei liegt (nicht im Manifest gespeichert).
  final String? path;

  Map<String, dynamic> toJson() => {
        'createdAt': createdAt.toIso8601String(),
        'appVersion': appVersion,
        'format': format,
        'ideas': ideas,
        'files': files,
        if (reason != null) 'reason': reason,
      };

  factory BackupInfo.fromJson(Map<String, dynamic> j, {String? path}) => BackupInfo(
        createdAt: DateTime.parse(j['createdAt'] as String),
        appVersion: j['appVersion'] as String? ?? '?',
        format: j['format'] as int? ?? 1,
        ideas: j['ideas'] as int? ?? 0,
        files: j['files'] as int? ?? 0,
        reason: j['reason'] as String?,
        path: path,
      );
}

class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Dateien, die nicht ins Backup gehören: halb geschriebene Dateien und versteckte Dateien.
bool _skip(String rel) => rel.endsWith('.tmp') || p.split(rel).any((s) => s.startsWith('.'));

/// Packt den ganzen Datenordner [rootPath] in die ZIP-Datei [zipPath].
/// Läuft in einem eigenen Isolate, damit die Oberfläche nicht hängt.
Future<BackupInfo> createBackup(String rootPath, String zipPath, {String? reason}) =>
    Isolate.run(() => _createBackup(rootPath, zipPath, reason));

Future<BackupInfo> _createBackup(String rootPath, String zipPath, String? reason) async {
  final root = Directory(rootPath);
  var ideas = 0, files = 0;
  final items = <(File, String)>[];
  await for (final f in root.list(recursive: true, followLinks: false)) {
    if (f is! File) continue;
    final rel = p.relative(f.path, from: rootPath);
    if (_skip(rel)) continue;
    items.add((f, p.posix.joinAll(p.split(rel))));
    final parts = p.split(rel);
    if (parts.length == 3 && parts[0] == 'entries' && parts[2] == 'entry.json') {
      if (!await _isDeleted(f)) ideas++;
    } else if (parts.length >= 4 && parts[0] == 'entries' && parts[2] == 'files') {
      files++;
    }
  }
  final info = BackupInfo(
    createdAt: DateTime.now(),
    appVersion: appVersion,
    format: await readDataFormat(rootPath),
    ideas: ideas,
    files: files,
    reason: reason,
    path: zipPath,
  );
  await Directory(p.dirname(zipPath)).create(recursive: true);
  final tmp = '$zipPath.tmp';
  final enc = ZipFileEncoder()..create(tmp);
  try {
    enc.addArchiveFile(ArchiveFile.string(backupManifestName, const JsonEncoder.withIndent('  ').convert(info.toJson())));
    for (final (f, name) in items) {
      // Bilder und PDFs sind schon gepackt, nochmal packen kostet nur Zeit.
      final stored = const {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.zip', '.pdf', '.mp4', '.mp3'}
          .contains(p.extension(name).toLowerCase());
      await enc.addFile(f, name, stored ? 0 : null);
    }
  } finally {
    await enc.close();
  }
  await File(tmp).rename(zipPath);
  return info;
}

Future<bool> _isDeleted(File f) async {
  try {
    return (jsonDecode(await f.readAsString()) as Map<String, dynamic>)['deleted'] == true;
  } catch (_) {
    return false;
  }
}

/// Formatnummer des Datenordners (1, wenn es noch keine `format.json` gibt).
Future<int> readDataFormat(String rootPath) async {
  final f = File(p.join(rootPath, 'format.json'));
  if (!await f.exists()) return 1;
  try {
    return (jsonDecode(await f.readAsString()) as Map<String, dynamic>)['format'] as int? ?? 1;
  } catch (_) {
    return 1;
  }
}

/// Liest nur die Beschreibung eines Backups. Wirft [BackupException], wenn es kein Backup dieser App ist.
Future<BackupInfo> readBackupInfo(String zipPath) => _readBackupInfo(zipPath, _BackupTexts());

/// Fehlertexte schon hier übersetzen: im Isolate ist die Übersetzung nicht geladen.
class _BackupTexts {
  final noZip = tr('Die Datei ist keine gültige ZIP-Datei.');
  final noBackup = tr('Die Datei ist kein Backup der Ideenablage.');
  final tooNew = tr('Backup von einer neueren Version ({0}). Bitte erst die App aktualisieren.');
}

Future<BackupInfo> _readBackupInfo(String zipPath, _BackupTexts t) => Isolate.run(() {
      final input = InputFileStream(zipPath);
      try {
        final Archive archive;
        try {
          archive = ZipDecoder().decodeStream(input);
        } catch (_) {
          throw BackupException(t.noZip);
        }
        final m = archive.findFile(backupManifestName);
        if (m == null) throw BackupException(t.noBackup);
        return BackupInfo.fromJson(jsonDecode(utf8.decode(m.content)) as Map<String, dynamic>, path: zipPath);
      } finally {
        input.closeSync();
      }
    });

/// Ersetzt den Datenordner [rootPath] durch den Inhalt des Backups [zipPath].
///
/// Erst wird alles in einen Nachbarordner entpackt und geprüft. Nur wenn das klappt,
/// wird der alte Ordner gegen den neuen getauscht; bei einem Fehler bleibt alles wie vorher.
Future<BackupInfo> restoreBackup(String rootPath, String zipPath) => _restoreBackup(rootPath, zipPath, _BackupTexts());

Future<BackupInfo> _restoreBackup(String rootPath, String zipPath, _BackupTexts t) => Isolate.run(() async {
      final input = InputFileStream(zipPath);
      final staging = Directory('$rootPath.wiederherstellen');
      final old = Directory('$rootPath.alt');
      try {
        final Archive archive;
        try {
          archive = ZipDecoder().decodeStream(input);
        } catch (_) {
          throw BackupException(t.noZip);
        }
        final m = archive.findFile(backupManifestName);
        if (m == null) throw BackupException(t.noBackup);
        final info = BackupInfo.fromJson(jsonDecode(utf8.decode(m.content)) as Map<String, dynamic>, path: zipPath);
        if (info.format > dataFormat) {
          throw BackupException(t.tooNew.replaceAll('{0}', info.appVersion));
        }
        if (await staging.exists()) await staging.delete(recursive: true);
        await staging.create(recursive: true);
        for (final f in archive) {
          if (!f.isFile || f.name == backupManifestName) continue;
          final target = safeZipTarget(staging.path, f.name);
          if (target == null) continue;
          await Directory(p.dirname(target)).create(recursive: true);
          final out = OutputFileStream(target);
          try {
            f.writeContent(out);
          } finally {
            await out.close();
          }
        }
        for (final d in ['categories', 'entries', 'events', 'tags', 'done', 'boards', 'worlds', 'types', 'maps']) {
          await Directory(p.join(staging.path, d)).create(recursive: true);
        }
        // Tauschen: alter Ordner beiseite, neuer an seine Stelle, alter weg.
        if (await old.exists()) await old.delete(recursive: true);
        final current = Directory(rootPath);
        if (await current.exists()) await current.rename(old.path);
        try {
          await staging.rename(rootPath);
        } catch (e) {
          if (await old.exists()) await old.rename(rootPath);
          rethrow;
        }
        if (await old.exists()) await old.delete(recursive: true);
        return info;
      } finally {
        input.closeSync();
        if (await staging.exists()) await staging.delete(recursive: true);
      }
    });

/// Pfad im Zielordner für einen Namen aus der ZIP-Datei, oder null wenn er aus dem Ordner herausführen würde.
String? safeZipTarget(String base, String name) {
  final norm = p.posix.normalize(name.replaceAll('\\', '/'));
  if (norm.startsWith('/') || norm == '..' || norm.startsWith('../') || norm.contains(':')) return null;
  final parts = p.posix.split(norm);
  if (parts.any((s) => s == '..' || s.isEmpty)) return null;
  return p.joinAll([base, ...parts]);
}

/// Verwaltet die automatischen Backups (die letzten [keep] bleiben erhalten).
class AutoBackups {
  AutoBackups(this.dir, {this.keep = 3});
  final Directory dir;
  final int keep;

  Future<List<BackupInfo>> list() async {
    if (!await dir.exists()) return [];
    final out = <BackupInfo>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.zip')) continue;
      try {
        out.add(await readBackupInfo(f.path));
      } catch (_) {}
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  Future<BackupInfo> create(String rootPath, String reason) async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'auto-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}.zip';
    final info = await createBackup(rootPath, p.join(dir.path, name), reason: reason);
    await _prune();
    return info;
  }

  Future<void> _prune() async {
    final files = <File>[];
    await for (final f in dir.list()) {
      if (f is File && p.basename(f.path).startsWith('auto-') && f.path.endsWith('.zip')) files.add(f);
    }
    // Die Namen enthalten Datum und Uhrzeit, also sortiert der Name auch nach Alter.
    files.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    for (final f in files.skip(keep)) {
      await f.delete();
    }
  }
}
