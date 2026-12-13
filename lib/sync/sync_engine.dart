import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../i18n.dart';

/// Datei auf der Gegenseite (Dropbox). [path] beginnt mit '/', so wie Dropbox ihn anzeigt.
class RemoteFile {
  RemoteFile(this.path, this.hash, this.modified);
  final String path;
  final String hash;
  final DateTime modified;
}

/// Gegenseite des Abgleichs. Dropbox ist eine Umsetzung, Tests benutzen eine im Speicher.
abstract class Remote {
  Future<List<RemoteFile>> listAll();

  /// Kleine Datei in den Speicher laden (zum Vergleichen von JSON-Dateien).
  Future<List<int>> download(String path);

  /// Datei direkt auf die Platte laden, ohne sie ganz im Speicher zu halten.
  Future<void> downloadTo(String path, File target);

  /// Lädt [file] hoch und gibt den content_hash zurück.
  Future<String> upload(String path, File file);
  Future<void> delete(String path);
}

/// Fehler, bei dem der ganze Abgleich abbrechen muss (z. B. Anmeldung ungültig).
class FatalSyncException implements Exception {
  FatalSyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SyncResult {
  int uploaded = 0, downloaded = 0, deletedLocal = 0, deletedRemote = 0, conflicts = 0;

  /// Dateien, die nicht abgeglichen werden konnten (Pfad und Grund). Der Rest läuft trotzdem durch.
  final failed = <String>[];
  bool get nothingChanged => uploaded + downloaded + deletedLocal + deletedRemote == 0;

  @override
  String toString() {
    if (nothingChanged) return tr('Alles aktuell');
    final parts = <String>[
      if (uploaded > 0) tr('{0} hochgeladen', {'0': uploaded}),
      if (downloaded > 0) tr('{0} heruntergeladen', {'0': downloaded}),
      if (deletedLocal + deletedRemote > 0) tr('{0} gelöscht', {'0': deletedLocal + deletedRemote}),
    ];
    return parts.join(', ');
  }
}

/// Dropbox content_hash: SHA-256 über die SHA-256-Werte aller 4-MB-Blöcke.
String dropboxContentHash(List<int> bytes) {
  const block = 4 * 1024 * 1024;
  final digests = <int>[];
  for (var i = 0; i < bytes.length; i += block) {
    final end = i + block < bytes.length ? i + block : bytes.length;
    digests.addAll(sha256.convert(bytes.sublist(i, end)).bytes);
  }
  return sha256.convert(digests).toString();
}

/// Wie [dropboxContentHash], liest die Datei aber in 4-MB-Stücken statt ganz in den Speicher.
Future<String> dropboxContentHashOfFile(File f) async {
  const block = 4 * 1024 * 1024;
  final digests = <int>[];
  final raf = await f.open();
  try {
    while (true) {
      final chunk = await raf.read(block);
      if (chunk.isEmpty) break;
      digests.addAll(sha256.convert(chunk).bytes);
      if (chunk.length < block) break;
    }
  } finally {
    await raf.close();
  }
  return sha256.convert(digests).toString();
}

class _Local {
  _Local(this.rel, this.file, this.hash, this.modified);
  final String rel; // z. B. entries/abc/entry.json
  final File file;
  final String hash;
  final DateTime modified;
}

/// Gleicht den Datenordner Datei für Datei ab.
///
/// Für jede Datei wird der Stand vom letzten Abgleich gemerkt (Hash). Daran erkennt der Abgleich,
/// welche Seite sich geändert hat. Haben sich beide geändert, gewinnt die neuere Version
/// (bei JSON-Dateien zählt das Feld updatedAt, sonst das Änderungsdatum).
/// Gelöschte Dateien werden auf der anderen Seite ebenfalls gelöscht.
class SyncEngine {
  SyncEngine({required this.root, required this.stateFile, required this.remote});
  final Directory root;
  final File stateFile;
  final Remote remote;

  /// Pfad (klein geschrieben) → Hash beim letzten Abgleich.
  Map<String, String> _state = {};

  /// Zwischenspeicher, damit nicht jedes Mal alle Dateien neu gehasht werden: Pfad → [Größe, mtime, Hash].
  Map<String, List<dynamic>> _hashCache = {};

  Future<void> _loadState() async {
    if (!await stateFile.exists()) return;
    try {
      final j = jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
      _state = (j['synced'] as Map<String, dynamic>? ?? {}).map((k, v) => MapEntry(k, v as String));
      _hashCache = (j['hashCache'] as Map<String, dynamic>? ?? {}).map((k, v) => MapEntry(k, v as List<dynamic>));
    } catch (_) {
      _state = {};
      _hashCache = {};
    }
  }

  Future<void> _saveState() async {
    await stateFile.parent.create(recursive: true);
    await stateFile.writeAsString(jsonEncode({'synced': _state, 'hashCache': _hashCache}));
  }

  Future<Map<String, _Local>> _listLocal() async {
    final out = <String, _Local>{};
    if (!await root.exists()) return out;
    await for (final f in root.list(recursive: true, followLinks: false)) {
      if (f is! File) continue;
      final rel = p.relative(f.path, from: root.path).replaceAll(r'\', '/');
      if (rel.endsWith('.tmp') || p.basename(rel).startsWith('.')) continue;
      final stat = await f.stat();
      final key = rel.toLowerCase();
      final cached = _hashCache[key];
      String hash;
      if (cached != null && cached[0] == stat.size && cached[1] == stat.modified.millisecondsSinceEpoch) {
        hash = cached[2] as String;
      } else {
        hash = await dropboxContentHashOfFile(f);
        _hashCache[key] = [stat.size, stat.modified.millisecondsSinceEpoch, hash];
      }
      out[key] = _Local(rel, f, hash, stat.modified);
    }
    return out;
  }

  Future<SyncResult> run() async {
    await _loadState();
    final result = SyncResult();
    final local = await _listLocal();
    final remoteList = await remote.listAll();
    final remoteMap = {for (final r in remoteList) r.path.substring(1).toLowerCase(): r};

    // Schutz: Ist eine Seite plötzlich komplett leer, wird nichts gelöscht, sondern neu aufgebaut.
    if (remoteMap.isEmpty && local.isNotEmpty || local.isEmpty && remoteMap.isNotEmpty) {
      _state = {};
    }

    final keys = {...local.keys, ...remoteMap.keys};
    try {
      for (final key in keys) {
        try {
          await _syncOne(key, local[key], remoteMap[key], result);
        } on SocketException {
          rethrow;
        } on FatalSyncException {
          rethrow;
        } catch (e) {
          // Eine Problemdatei (z. B. von Dropbox abgelehnt) hält nicht den ganzen Abgleich auf.
          final name = local[key]?.rel ?? remoteMap[key]?.path.substring(1) ?? key;
          result.failed.add('$name (${_short(e)})');
        }
      }
    } catch (_) {
      // Was bis hierher geklappt hat, bleibt gemerkt.
      await _saveState();
      rethrow;
    }
    _state.removeWhere((k, _) => !keys.contains(k));
    _hashCache.removeWhere((k, _) => !_state.containsKey(k));
    await _saveState();
    return result;
  }

  Future<void> _syncOne(String key, _Local? l, RemoteFile? r, SyncResult result) async {
    final last = _state[key];

    if (l != null && r != null) {
      if (l.hash == r.hash) {
        _state[key] = l.hash;
        return;
      }
      final localChanged = l.hash != last;
      final remoteChanged = r.hash != last;
      var upload = localChanged && !remoteChanged;
      List<int>? remoteBytes;
      if (localChanged && remoteChanged) {
        result.conflicts++;
        (upload, remoteBytes) = await _localIsNewer(l, r);
      }
      if (upload) {
        _state[key] = await remote.upload('/${l.rel}', l.file);
        result.uploaded++;
      } else {
        await _download(r, l.file, bytes: remoteBytes);
        result.downloaded++;
      }
    } else if (l != null) {
      if (last != null && last == l.hash) {
        // War schon abgeglichen und wurde in Dropbox gelöscht.
        await l.file.delete();
        _state.remove(key);
        _hashCache.remove(key);
        result.deletedLocal++;
      } else {
        _state[key] = await remote.upload('/${l.rel}', l.file);
        result.uploaded++;
      }
    } else if (r != null) {
      if (last != null && last == r.hash) {
        // War schon abgeglichen und wurde hier gelöscht.
        await remote.delete(r.path);
        _state.remove(key);
        result.deletedRemote++;
      } else {
        await _download(r, File(p.join(root.path, r.path.substring(1))));
        result.downloaded++;
      }
    }
  }

  static String _short(Object e) {
    final t = e.toString().replaceAll(RegExp(r'\s+'), ' ');
    return t.length > 120 ? '${t.substring(0, 120)}…' : t;
  }

  Future<void> _download(RemoteFile r, File target, {List<int>? bytes}) async {
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    if (bytes != null) {
      await tmp.writeAsBytes(bytes);
    } else {
      await remote.downloadTo(r.path, tmp);
    }
    await tmp.rename(target.path);
    final stat = await target.stat();
    final key = r.path.substring(1).toLowerCase();
    final hash = bytes != null ? dropboxContentHash(bytes) : await dropboxContentHashOfFile(target);
    _hashCache[key] = [stat.size, stat.modified.millisecondsSinceEpoch, hash];
    _state[key] = hash;
  }

  /// Welche Seite ist neuer? Bei JSON wird die Dropbox-Fassung dafür geladen und zurückgegeben,
  /// damit sie nicht ein zweites Mal heruntergeladen werden muss.
  Future<(bool, List<int>?)> _localIsNewer(_Local l, RemoteFile r) async {
    if (l.rel.endsWith('.json')) {
      List<int>? bytes;
      try {
        final lj = jsonDecode(await l.file.readAsString()) as Map<String, dynamic>;
        bytes = await remote.download(r.path);
        final rj = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final lu = DateTime.tryParse(lj['updatedAt'] as String? ?? '');
        final ru = DateTime.tryParse(rj['updatedAt'] as String? ?? '');
        if (lu != null && ru != null) return (!lu.isBefore(ru), bytes);
      } on SocketException {
        rethrow;
      } catch (_) {}
      return (!l.modified.isBefore(r.modified), bytes);
    }
    return (!l.modified.isBefore(r.modified), null);
  }
}
