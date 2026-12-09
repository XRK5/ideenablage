import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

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
  Future<List<int>> download(String path);

  /// Gibt den content_hash der hochgeladenen Datei zurück.
  Future<String> upload(String path, List<int> bytes);
  Future<void> delete(String path);
}

class SyncResult {
  int uploaded = 0, downloaded = 0, deletedLocal = 0, deletedRemote = 0, conflicts = 0;
  bool get nothingChanged => uploaded + downloaded + deletedLocal + deletedRemote == 0;

  @override
  String toString() {
    if (nothingChanged) return 'Alles aktuell';
    final parts = <String>[
      if (uploaded > 0) '$uploaded hochgeladen',
      if (downloaded > 0) '$downloaded heruntergeladen',
      if (deletedLocal + deletedRemote > 0) '${deletedLocal + deletedRemote} gelöscht',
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
        hash = dropboxContentHash(await f.readAsBytes());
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
    for (final key in keys) {
      final l = local[key];
      final r = remoteMap[key];
      final last = _state[key];

      if (l != null && r != null) {
        if (l.hash == r.hash) {
          _state[key] = l.hash;
          continue;
        }
        final localChanged = l.hash != last;
        final remoteChanged = r.hash != last;
        var upload = localChanged && !remoteChanged;
        if (localChanged && remoteChanged) {
          result.conflicts++;
          upload = await _localIsNewer(l, r);
        }
        if (upload) {
          _state[key] = await remote.upload('/${l.rel}', await l.file.readAsBytes());
          result.uploaded++;
        } else {
          await _download(r, l.file);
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
          _state[key] = await remote.upload('/${l.rel}', await l.file.readAsBytes());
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
    _state.removeWhere((k, _) => !keys.contains(k));
    _hashCache.removeWhere((k, _) => !_state.containsKey(k));
    await _saveState();
    return result;
  }

  Future<void> _download(RemoteFile r, File target) async {
    final bytes = await remote.download(r.path);
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes);
    await tmp.rename(target.path);
    final stat = await target.stat();
    final key = r.path.substring(1).toLowerCase();
    final hash = dropboxContentHash(bytes);
    _hashCache[key] = [stat.size, stat.modified.millisecondsSinceEpoch, hash];
    _state[key] = hash;
  }

  Future<bool> _localIsNewer(_Local l, RemoteFile r) async {
    if (l.rel.endsWith('.json')) {
      try {
        final lj = jsonDecode(await l.file.readAsString()) as Map<String, dynamic>;
        final rj = jsonDecode(utf8.decode(await remote.download(r.path))) as Map<String, dynamic>;
        final lu = DateTime.tryParse(lj['updatedAt'] as String? ?? '');
        final ru = DateTime.tryParse(rj['updatedAt'] as String? ?? '');
        if (lu != null && ru != null) return !lu.isBefore(ru);
      } catch (_) {}
    }
    return !l.modified.isBefore(r.modified);
  }
}
