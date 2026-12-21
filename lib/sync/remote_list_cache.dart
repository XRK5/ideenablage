import 'dart:convert';
import 'dart:io';

import 'sync_engine.dart';

/// Ruft eine Dropbox-Schnittstelle auf (z. B. `files/list_folder`) und gibt die Antwort zurück.
typedef ListRpc = Future<Map<String, dynamic>> Function(String endpoint, Map<String, dynamic> args);

/// Fehler, mit dem Dropbox einen alten oder ungültigen Cursor ablehnt (HTTP 409).
class ListCursorInvalid implements Exception {
  const ListCursorInvalid();
}

/// Merkt sich die Dropbox-Dateiliste samt Cursor auf der Platte.
///
/// Statt bei jedem Abgleich die komplette Liste aller Dateien zu holen, fragt die App nur noch
/// „was hat sich seit dem letzten Mal geändert?“ (`list_folder/continue`). Hat sich nichts geändert,
/// ist das eine winzige Antwort, und die Datei hier wird auch nicht neu geschrieben.
///
/// Zur Sicherheit wird trotzdem ab und zu (nach [maxAge]) und auf Wunsch ([list] mit `fresh`) die
/// ganze Liste neu geholt.
class RemoteListCache {
  RemoteListCache(this.file, {this.owner = '', this.maxAge = const Duration(hours: 24)});

  final File file;

  /// Kennung der Anmeldung: Eine Liste einer anderen Anmeldung (anderes Konto) wird nicht benutzt.
  final String owner;
  final Duration maxAge;

  /// Cursor nach der letzten Abfrage (zum Vergleichen: hat sich in Dropbox etwas geändert?).
  String? cursor;

  /// Die letzte Abfrage hat die ganze Liste neu geholt.
  bool lastWasFull = false;

  static const _version = 1;

  /// Aktuelle Dateiliste der Dropbox. [now] nur für Tests.
  Future<List<RemoteFile>> list(ListRpc rpc, {bool fresh = false, DateTime? now}) async {
    final at = now ?? DateTime.now();
    final saved = fresh ? null : await _load();
    if (saved != null && at.difference(saved.fullAt) < maxAge && at.isAfter(saved.fullAt.subtract(const Duration(minutes: 5)))) {
      try {
        final changed = await _applyChanges(rpc, saved);
        if (changed) await _save(saved);
        cursor = saved.cursor;
        lastWasFull = false;
        return saved.toList();
      } on ListCursorInvalid {
        // Cursor abgelaufen (z. B. sehr lange nicht abgeglichen): ganze Liste neu holen.
      }
    }
    final full = await _fullList(rpc, at);
    await _save(full);
    cursor = full.cursor;
    lastWasFull = true;
    return full.toList();
  }

  /// Ganze Liste ohne Merken (wenn kein Speicherort angegeben ist).
  static Future<List<RemoteFile>> fullListOnly(ListRpc rpc) async =>
      (await RemoteListCache(File(''))._fullList(rpc, DateTime.now())).toList();

  /// Gespeicherte Liste verwerfen (z. B. beim Trennen von Dropbox).
  Future<void> clear() async {
    cursor = null;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<_Listing> _fullList(ListRpc rpc, DateTime at) async {
    final out = _Listing({}, '', at);
    var j = await rpc('files/list_folder', {'path': '', 'recursive': true, 'include_deleted': false});
    while (true) {
      for (final e in (j['entries'] as List).cast<Map<String, dynamic>>()) {
        out.apply(e);
      }
      out.cursor = j['cursor'] as String? ?? '';
      if (j['has_more'] != true) break;
      j = await rpc('files/list_folder/continue', {'cursor': j['cursor']});
    }
    return out;
  }

  /// Holt nur die Änderungen seit [l.cursor] und trägt sie ein. Gibt zurück, ob sich etwas geändert hat.
  Future<bool> _applyChanges(ListRpc rpc, _Listing l) async {
    var changed = false;
    var c = l.cursor;
    while (true) {
      final j = await rpc('files/list_folder/continue', {'cursor': c});
      final entries = (j['entries'] as List).cast<Map<String, dynamic>>();
      for (final e in entries) {
        l.apply(e);
      }
      final next = j['cursor'] as String? ?? c;
      // Ohne Änderungen den alten Cursor behalten: Er bleibt gültig, und die Datei muss nicht neu geschrieben werden.
      if (entries.isNotEmpty || j['has_more'] == true) {
        changed = true;
        c = next;
      }
      if (j['has_more'] != true) break;
    }
    l.cursor = c;
    return changed;
  }

  Future<_Listing?> _load() async {
    try {
      if (!await file.exists()) return null;
      final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (j['v'] != _version || j['owner'] != owner) return null;
      final cursor = j['cursor'] as String?;
      final fullAt = DateTime.tryParse(j['fullAt'] as String? ?? '');
      if (cursor == null || cursor.isEmpty || fullAt == null) return null;
      final files = <String, List<String>>{};
      (j['files'] as Map<String, dynamic>).forEach((k, v) => files[k] = (v as List).cast<String>());
      return _Listing(files, cursor, fullAt);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(_Listing l) async {
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'v': _version,
        'owner': owner,
        'cursor': l.cursor,
        'fullAt': l.fullAt.toUtc().toIso8601String(),
        'files': l.files,
      }));
      await tmp.rename(file.path);
    } catch (_) {
      // Ohne gespeicherte Liste wird beim nächsten Mal eben wieder die ganze geholt.
    }
  }
}

class _Listing {
  _Listing(this.files, this.cursor, this.fullAt);

  /// path_lower → [path_display, content_hash, server_modified]
  final Map<String, List<String>> files;
  String cursor;
  final DateTime fullAt;

  void apply(Map<String, dynamic> e) {
    final lower = (e['path_lower'] as String? ?? (e['path_display'] as String? ?? '').toLowerCase());
    if (lower.isEmpty) return;
    switch (e['.tag']) {
      case 'file':
        files[lower] = [
          e['path_display'] as String? ?? lower,
          e['content_hash'] as String? ?? '',
          e['server_modified'] as String? ?? '',
        ];
      case 'deleted':
        // Gelöscht kann eine Datei oder ein ganzer Ordner sein: dann fällt alles darunter mit weg.
        files.remove(lower);
        final prefix = '$lower/';
        files.removeWhere((k, _) => k.startsWith(prefix));
      default:
        // Ordner selbst interessieren nicht.
        break;
    }
  }

  List<RemoteFile> toList() => [
        for (final v in files.values)
          RemoteFile(v[0], v[1], DateTime.tryParse(v[2])?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0)),
      ];
}
