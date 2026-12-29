import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../board_merge.dart';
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

  /// Ältere Fassungen, die nach einem Konflikt als Kopie aufgehoben wurden.
  int copies = 0;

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
      if (copies > 0) countLabel(copies, tr('1 ältere Fassung als Kopie aufgehoben'), tr('{n} ältere Fassungen als Kopie aufgehoben')),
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

/// Verwandelt Dateien auf dem Weg in die Dropbox und zurück (Verschlüsselung, siehe crypto.dart).
/// Wichtig: gleicher Inhalt muss dieselbe verwandelte Datei ergeben, sonst erkennt der Abgleich
/// unveränderte Dateien nicht.
abstract class SyncCodec {
  /// Kennung, z. B. Schlüssel-ID. Ändert sie sich, werden alle Hashes neu berechnet.
  String get id;

  /// Gilt der Codec für diese Datei? (Manche Dateien bleiben lesbar.)
  bool handles(String rel);

  /// Ist [head] (Dateianfang) schon verwandelt?
  bool isEncoded(List<int> head);

  /// content_hash der verwandelten Fassung von [f].
  Future<String> encodedHash(File f, String rel);

  /// Verwandelte Fassung von [f] als temporäre Datei (der Aufrufer löscht sie).
  Future<File> encodeToTemp(File f, String rel);

  /// [src] zurückverwandeln nach [dst]. Nicht verwandelte Dateien werden nur kopiert.
  Future<void> decodeFile(File src, File dst, String rel);
  List<int> decodeBytes(List<int> data, String rel);
}

/// Datei, die nicht abgeglichen wird: Schlüsseldatei der Verschlüsselung (verwaltet der SyncService).
const keyFileName = 'crypt.json';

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
  SyncEngine({
    required this.root,
    required this.stateFile,
    required this.remote,
    this.codec,
    this.folderId,
    this.adoptLegacyFolder = false,
    this.downloadOnly = false,
    this.parallel = 4,
  });
  final Directory root;

  /// Kennung des Datenordners (siehe AppStore.folderId). Gehört der gemerkte Stand zu einem anderen
  /// Ordner, wird er verworfen: Dann gilt hier alles als neu, es wird geholt und nichts gelöscht.
  final String? folderId;

  /// Der gemerkte Stand stammt von einer älteren Version ohne Ordner-Kennung und der Ordner hatte
  /// schon Daten: dann gehört der Stand zu diesem Ordner.
  final bool adoptLegacyFolder;

  /// Nur herunterladen (Mini-Kalender): Dropbox wird nie verändert. Was hier neu oder geändert ist,
  /// bleibt liegen, bis die große App abgleicht.
  final bool downloadOnly;

  /// So viele Dateien werden gleichzeitig abgeglichen.
  final int parallel;

  /// Ordner, zu dem der gemerkte Stand gehört.
  String? _stateFolder;
  final File stateFile;
  final Remote remote;

  /// Verschlüsselung der Dropbox-Kopie, oder null (Dateien bleiben lesbar).
  final SyncCodec? codec;
  String get _mode => codec?.id ?? 'plain';

  /// Dateien, die hier nicht gelesen werden konnten: diesmal überspringen.
  final _skip = <String, String>{};

  /// Pfad (klein geschrieben) → Hash beim letzten Abgleich.
  Map<String, String> _state = {};

  /// Zwischenspeicher, damit nicht jedes Mal alle Dateien neu gehasht werden: Pfad → [Größe, mtime, Hash].
  Map<String, List<dynamic>> _hashCache = {};

  /// Inhalt der Zustandsdatei, wie er zuletzt gelesen oder geschrieben wurde: Ist der neue Stand
  /// gleich, wird die Datei nicht neu geschrieben (spart bei jedem Abgleich ohne Änderung einen Schreibvorgang).
  String? _savedState;

  Future<void> _loadState() async {
    _savedState = null;
    if (!await stateFile.exists()) return;
    try {
      final raw = await stateFile.readAsString();
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _savedState = raw;
      _state = (j['synced'] as Map<String, dynamic>? ?? {}).map((k, v) => MapEntry(k, v as String));
      _stateFolder = j['folder'] as String?;
      _hashCache = (j['hashCache'] as Map<String, dynamic>? ?? {}).map((k, v) => MapEntry(k, v as List<dynamic>));
      // Verschlüsselung an- oder ausgeschaltet: die gemerkten Hashes passen nicht mehr.
      if ((j['mode'] as String? ?? 'plain') != _mode) _hashCache = {};
    } catch (_) {
      _state = {};
      _hashCache = {};
      _stateFolder = null;
    }
  }

  Future<void> _saveState() async {
    final raw = jsonEncode({
      'synced': _state,
      'hashCache': _hashCache,
      'mode': _mode,
      if (_stateFolder != null) 'folder': _stateFolder,
    });
    if (raw == _savedState && await stateFile.exists()) return;
    await stateFile.parent.create(recursive: true);
    final tmp = File('${stateFile.path}.tmp');
    await tmp.writeAsString(raw);
    await tmp.rename(stateFile.path);
    _savedState = raw;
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
        final c = codec;
        if (c != null && c.handles(rel)) {
          try {
            hash = await _encodedHashRepairing(c, f, rel);
          } on SocketException {
            rethrow;
          } catch (e) {
            _skip[key] = '$rel (${_short(e)})';
            continue;
          }
        } else {
          hash = await dropboxContentHashOfFile(f);
        }
        final now = await f.stat();
        _hashCache[key] = [now.size, now.modified.millisecondsSinceEpoch, hash];
        out[key] = _Local(rel, f, hash, now.modified);
        continue;
      }
      out[key] = _Local(rel, f, hash, stat.modified);
    }
    return out;
  }

  /// Hash der verschlüsselten Fassung. Liegt hier schon eine verschlüsselte Datei (z. B. von einer
  /// alten App-Version heruntergeladen), wird sie vorher entschlüsselt.
  Future<String> _encodedHashRepairing(SyncCodec c, File f, String rel) async {
    final raf = await f.open();
    List<int> head;
    try {
      head = await raf.read(16);
    } finally {
      await raf.close();
    }
    if (c.isEncoded(head)) {
      final tmp = File('${f.path}.r.tmp');
      await c.decodeFile(f, tmp, rel);
      await tmp.rename(f.path);
    }
    return c.encodedHash(f, rel);
  }

  /// Ergebnis des laufenden (oder abgebrochenen) Abgleichs. Bricht der Abgleich mitten drin ab
  /// (z. B. Dropbox antwortet nicht), steht hier, was bis dahin schon heruntergeladen wurde.
  SyncResult result = SyncResult();

  /// [remoteList]: schon abgerufene Dateiliste der Dropbox (sonst wird sie hier geholt).
  Future<SyncResult> run({List<RemoteFile>? remoteList}) async {
    final result = this.result = SyncResult();
    await _loadState();
    _skip.clear();
    final id = folderId;
    if (id != null && _stateFolder != id) {
      // Anderer, neuer oder ausgetauschter Datenordner: Was hier fehlt, wurde nicht gelöscht, sondern
      // war nie da. Deshalb wie ein neues Gerät abgleichen (holen und zusammenführen, nichts löschen).
      if (!(_stateFolder == null && adoptLegacyFolder)) {
        _state = {};
        _hashCache = {};
      }
      _stateFolder = id;
    }
    final local = await _listLocal()
      ..remove(keyFileName);
    remoteList ??= await remote.listAll();
    final remoteMap = {for (final r in remoteList) r.path.substring(1).toLowerCase(): r}..remove(keyFileName);

    // Schutz: Ist eine Seite plötzlich komplett leer, wird nichts gelöscht, sondern neu aufgebaut.
    if (remoteMap.isEmpty && local.isNotEmpty || local.isEmpty && remoteMap.isNotEmpty) {
      _state = {};
    }

    final keys = {...local.keys, ...remoteMap.keys, ..._skip.keys};
    result.failed.addAll(_skip.values);
    try {
      // Mehrere Dateien gleichzeitig übertragen ([parallel]): Bei vielen kleinen Dateien (z. B. 200
      // importierte Termine) wartet sonst jede einzeln auf ihre Antwort.
      final queue = [for (final key in keys) if (!_skip.containsKey(key)) key];
      var next = 0;
      Object? abort;
      StackTrace? abortTrace;
      Future<void> worker() async {
        while (abort == null && next < queue.length) {
          final key = queue[next++];
          try {
            await _syncOne(key, local[key], remoteMap[key], result);
          } on SocketException catch (e, s) {
            abort ??= e;
            abortTrace ??= s;
          } on TimeoutException catch (e, s) {
            // Dropbox antwortet nicht: abbrechen statt bei jeder weiteren Datei erneut zu warten.
            abort ??= e;
            abortTrace ??= s;
          } on FatalSyncException catch (e, s) {
            abort ??= e;
            abortTrace ??= s;
          } catch (e) {
            // Eine Problemdatei (z. B. von Dropbox abgelehnt) hält nicht den ganzen Abgleich auf.
            final name = local[key]?.rel ?? remoteMap[key]?.path.substring(1) ?? key;
            result.failed.add('$name (${_short(e)})');
          }
        }
      }

      await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
      if (abort != null) Error.throwWithStackTrace(abort!, abortTrace!);
    } catch (_) {
      // Was bis hierher geklappt hat, bleibt gemerkt.
      await _saveState();
      rethrow;
    }
    _state.removeWhere((k, _) => !keys.contains(k));
    _hashCache.removeWhere((k, _) => !_state.containsKey(k));
    await _saveState();
    await _pruneBases();
    return result;
  }

  // ---- Storyboards und Landkarten: letzter gemeinsamer Stand, damit beim Abgleich zusammengeführt werden kann ----
  Directory get _baseDir => Directory(p.join(stateFile.parent.path, 'sync_base'));
  static bool _canMerge(String key) => (key.startsWith('boards/') || key.startsWith('maps/')) && key.endsWith('.json');
  File _baseFile(String key) => File(p.join(_baseDir.path, key.replaceAll('/', '__')));

  /// Merkt sich [f] (unverschlüsselt, so wie hier gespeichert) als gemeinsamen Stand.
  Future<void> _keepBase(String key, File f) async {
    if (!_canMerge(key)) return;
    try {
      await _baseDir.create(recursive: true);
      await f.copy(_baseFile(key).path);
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _readBase(String key) async {
    try {
      final f = _baseFile(key);
      if (!await f.exists()) return null;
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pruneBases() async {
    try {
      if (!await _baseDir.exists()) return;
      await for (final f in _baseDir.list()) {
        final key = p.basename(f.path).replaceAll('__', '/');
        if (!_state.containsKey(key)) await f.delete();
      }
    } catch (_) {}
  }

  /// Beide Seiten haben das Storyboard oder die Landkarte geändert: Karten, Abschnitte, Pfeile, Pins und
  /// Stempel einzeln zusammenführen, hier speichern und hochladen.
  Future<bool> _mergeBoth(String key, _Local l, RemoteFile r) async {
    try {
      final lj = jsonDecode(await l.file.readAsString()) as Map<String, dynamic>;
      final bytes = await remote.download(r.path);
      final c = codec;
      final plain = c != null && c.handles(l.rel) ? c.decodeBytes(bytes, l.rel) : bytes;
      final rj = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      // Ohne abgeglichenen Stand (z. B. neu verbunden) ist der alte gemeinsame Stand nicht verlässlich.
      final merge = key.startsWith('maps/') ? mergeMapJson : mergeBoardJson;
      final merged = merge(_state[key] == null ? null : await _readBase(key), lj, rj);
      final tmp = File('${l.file.path}.m.tmp');
      await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(merged));
      await tmp.rename(l.file.path);
      _hashCache.remove(key);
      _state[key] = await _upload(l);
      await _keepBase(key, l.file);
      return true;
    } on SocketException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  Future<void> _syncOne(String key, _Local? l, RemoteFile? r, SyncResult result) async {
    if (downloadOnly) return _pullOne(key, l, r, result);
    final last = _state[key];

    if (l != null && r != null) {
      if (l.hash == r.hash) {
        _state[key] = l.hash;
        if (_canMerge(key) && !await _baseFile(key).exists()) await _keepBase(key, l.file);
        return;
      }
      final localChanged = l.hash != last;
      final remoteChanged = r.hash != last;
      var upload = localChanged && !remoteChanged;
      List<int>? remoteBytes;
      Map<String, dynamic>? older;
      if (localChanged && remoteChanged) {
        result.conflicts++;
        if (_canMerge(key) && await _mergeBoth(key, l, r)) {
          // Zusammengeführt: hier neu geschrieben (neu einlesen) und hochgeladen.
          result.uploaded++;
          result.downloaded++;
          return;
        }
        final (newer, bytes, lj, rj) = await _localIsNewer(l, r);
        upload = newer;
        remoteBytes = bytes;
        if (lj != null && rj != null) older = olderCopy(key, upload ? lj : rj, upload ? rj : lj);
      }
      if (upload) {
        _state[key] = await _upload(l);
        result.uploaded++;
      } else {
        await _download(r, l.file, bytes: remoteBytes);
        result.downloaded++;
      }
      if (older != null) await _saveCopy(key, older, result);
      await _keepBase(key, l.file);
    } else if (l != null) {
      if (last != null && last == l.hash) {
        // War schon abgeglichen und wurde in Dropbox gelöscht.
        await l.file.delete();
        _state.remove(key);
        _hashCache.remove(key);
        result.deletedLocal++;
      } else {
        _state[key] = await _upload(l);
        result.uploaded++;
        await _keepBase(key, l.file);
      }
    } else if (r != null) {
      if (last != null && last == r.hash) {
        // War schon abgeglichen und wurde hier gelöscht.
        await remote.delete(r.path);
        _state.remove(key);
        result.deletedRemote++;
      } else {
        final target = File(p.join(root.path, r.path.substring(1)));
        await _download(r, target);
        result.downloaded++;
        await _keepBase(key, target);
      }
    }
  }

  /// Idee oder Termin wurde auf zwei Geräten geändert: Die neuere Fassung gilt, die ältere kommt als
  /// eigene Idee bzw. eigener Termin dazu. null, wenn dabei nichts Geschriebenes verloren ginge.
  static Map<String, dynamic>? olderCopy(String key, Map<String, dynamic> winner, Map<String, dynamic> loser) {
    final entry = key.startsWith('entries/') && key.endsWith('/entry.json');
    if (!entry && !(key.startsWith('events/') && key.endsWith('.json'))) return null;
    if (loser['deleted'] == true) return null;
    final fields = entry
        ? const ['title', 'text', 'fields']
        : const ['title', 'note', 'location', 'start', 'end', 'allDay', 'repeat'];
    bool empty(Object? v) => v == null || (v is String && v.trim().isEmpty) || (v is Map && v.isEmpty);
    if (fields.every((k) => empty(loser[k]) || jsonEncode(loser[k]) == jsonEncode(winner[k]))) return null;
    if (empty(loser['title']) && empty(loser['text']) && empty(loser['fields']) && entry) return null;
    final id = const Uuid().v4();
    final title = (loser['title'] as String? ?? '').trim();
    return {
      ...loser,
      'id': id,
      'title': tr('{0} (ältere Fassung)', {'0': title.isEmpty ? tr('Ohne Titel') : title}),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      // Nicht doppelt erinnern oder oben anheften.
      if (entry) ...{'reminderAt': null, 'pinned': false, 'links': [loser['id']], 'calendarLinks': const <Object>[]},
      if (!entry) 'reminderMinutes': null,
    };
  }

  Future<void> _saveCopy(String key, Map<String, dynamic> copy, SyncResult result) async {
    final id = copy['id'] as String;
    final rel = key.startsWith('entries/') ? 'entries/$id/entry.json' : 'events/$id.json';
    final f = File(p.join(root.path, rel));
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(copy));
    await tmp.rename(f.path);
    result
      ..copies += 1
      ..downloaded += 1; // hier dazugekommen: neu einlesen
    await _upload(_Local(rel, f, '', DateTime.now()));
    result.uploaded++;
  }

  /// Nur herunterladen: holt, was nur in Dropbox geändert wurde, und löscht hier, was dort gelöscht
  /// wurde. Alles andere (hier geändert, beide geändert, hier gelöscht) bleibt für die große App.
  Future<void> _pullOne(String key, _Local? l, RemoteFile? r, SyncResult result) async {
    final last = _state[key];
    if (l != null && r != null) {
      if (l.hash == r.hash) {
        _state[key] = l.hash;
        if (_canMerge(key) && !await _baseFile(key).exists()) await _keepBase(key, l.file);
        return;
      }
      if (l.hash != last || r.hash == last) return;
      await _download(r, l.file);
      result.downloaded++;
      await _keepBase(key, l.file);
    } else if (l != null) {
      if (last == null || last != l.hash) return;
      await l.file.delete();
      _state.remove(key);
      _hashCache.remove(key);
      result.deletedLocal++;
    } else if (r != null) {
      if (last != null) return;
      final target = File(p.join(root.path, r.path.substring(1)));
      await _download(r, target);
      result.downloaded++;
      await _keepBase(key, target);
    }
  }

  static String _short(Object e) {
    final t = e.toString().replaceAll(RegExp(r'\s+'), ' ');
    return t.length > 120 ? '${t.substring(0, 120)}…' : t;
  }

  Future<String> _upload(_Local l) async {
    final c = codec;
    if (c == null || !c.handles(l.rel)) return remote.upload('/${l.rel}', l.file);
    final enc = await c.encodeToTemp(l.file, l.rel);
    try {
      return await remote.upload('/${l.rel}', enc);
    } finally {
      if (await enc.exists()) await enc.delete();
    }
  }

  Future<void> _download(RemoteFile r, File target, {List<int>? bytes}) async {
    await target.parent.create(recursive: true);
    final rel = r.path.substring(1);
    final key = rel.toLowerCase();
    final c = codec != null && codec!.handles(rel) ? codec : null;
    final tmp = File('${target.path}.tmp');
    String hash;
    if (c == null) {
      if (bytes != null) {
        await tmp.writeAsBytes(bytes);
      } else {
        await remote.downloadTo(r.path, tmp);
      }
      await tmp.rename(target.path);
      hash = bytes != null ? dropboxContentHash(bytes) : await dropboxContentHashOfFile(target);
    } else {
      bool encoded;
      if (bytes != null) {
        encoded = c.isEncoded(bytes);
        await tmp.writeAsBytes(c.decodeBytes(bytes, rel));
      } else {
        final raw = File('${target.path}.c.tmp');
        await remote.downloadTo(r.path, raw);
        try {
          final raf = await raw.open();
          try {
            encoded = c.isEncoded(await raf.read(16));
          } finally {
            await raf.close();
          }
          await c.decodeFile(raw, tmp, rel);
        } finally {
          if (await raw.exists()) await raw.delete();
        }
      }
      await tmp.rename(target.path);
      // Gleicher Inhalt ergibt dieselbe verschlüsselte Datei: ihr Hash ist der aus der Dropbox.
      // War die Datei dort noch lesbar (vor dem Umstellen), wird sie beim nächsten Mal verschlüsselt hochgeladen.
      hash = encoded ? r.hash : await c.encodedHash(target, rel);
    }
    final stat = await target.stat();
    _hashCache[key] = [stat.size, stat.modified.millisecondsSinceEpoch, hash];
    _state[key] = hash;
  }

  /// Welche Seite ist neuer? Bei JSON wird die Dropbox-Fassung dafür geladen und zurückgegeben,
  /// damit sie nicht ein zweites Mal heruntergeladen werden muss.
  Future<(bool, List<int>?, Map<String, dynamic>?, Map<String, dynamic>?)> _localIsNewer(_Local l, RemoteFile r) async {
    if (l.rel.endsWith('.json')) {
      List<int>? bytes;
      Map<String, dynamic>? lj, rj;
      try {
        lj = jsonDecode(await l.file.readAsString()) as Map<String, dynamic>;
        bytes = await remote.download(r.path);
        final c = codec;
        final plain = c != null && c.handles(l.rel) ? c.decodeBytes(bytes, l.rel) : bytes;
        rj = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        final lu = DateTime.tryParse(lj['updatedAt'] as String? ?? '');
        final ru = DateTime.tryParse(rj['updatedAt'] as String? ?? '');
        if (lu != null && ru != null) return (!lu.isBefore(ru), bytes, lj, rj);
      } on SocketException {
        rethrow;
      } catch (_) {}
      return (!l.modified.isBefore(r.modified), bytes, lj, rj);
    }
    return (!l.modified.isBefore(r.modified), null, null, null);
  }
}
