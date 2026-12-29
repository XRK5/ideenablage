import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../i18n.dart';
import 'remote_list_cache.dart';
import 'sync_engine.dart';

class DropboxException implements Exception {
  DropboxException(this.message, {this.status});
  final String message;

  /// HTTP-Status der Antwort, falls bekannt.
  final int? status;
  @override
  String toString() => message;

  /// Verständliche Meldung zu einer Fehlerantwort. [body] nur, wenn sonst nichts passt.
  factory DropboxException.http(int status, {String body = '', String path = ''}) {
    final file = path.isEmpty ? '' : ' (${path.startsWith('/') ? path.substring(1) : path})';
    final text = switch (status) {
      401 => tr('Dropbox-Zugang ungültig, bitte in den Einstellungen neu verbinden.'),
      429 => tr('Dropbox bremst gerade wegen vieler Anfragen. Bitte später nochmal abgleichen.'),
      >= 500 => tr('Dropbox ist gerade gestört (Fehler {0}). Bitte später nochmal abgleichen.', {'0': status}),
      _ when body.contains('insufficient_space') => tr('Deine Dropbox ist voll.'),
      _ => tr('Dropbox-Fehler {0}{1}', {'0': status, '1': body.isEmpty ? file : '$file: $body'}),
    };
    return DropboxException(text, status: status);
  }
}

/// Speicherplatz des Dropbox-Kontos in Byte.
class SpaceUsage {
  const SpaceUsage(this.used, this.allocated);
  final int used;
  final int allocated;

  /// Liest die Antwort von `users/get_space_usage` (Einzelkonto oder Team).
  factory SpaceUsage.fromApi(Map<String, dynamic> j) {
    final a = (j['allocation'] as Map?)?.cast<String, dynamic>() ?? const {};
    final allocated = (a['allocated'] as num?)?.toInt() ?? 0;
    if (a['.tag'] == 'team') return SpaceUsage((a['used'] as num?)?.toInt() ?? 0, allocated);
    return SpaceUsage((j['used'] as num?)?.toInt() ?? 0, allocated);
  }

  int get free => max(0, allocated - used);

  /// Freier Anteil in Prozent (0–100), null wenn Dropbox keine Größe nennt.
  double? get freePercent => allocated <= 0 ? null : free * 100 / allocated;
}

/// Anmeldung per OAuth mit PKCE: Die App bekommt nie dein Passwort, nur einen widerrufbaren Zugang
/// zu ihrem eigenen Ordner (`Dropbox/Apps/<App-Name>`).
class DropboxAuth {
  DropboxAuth(this.appKey);
  final String appKey;
  String? _verifier;

  Uri authorizeUrl() {
    final rnd = Random.secure();
    _verifier = base64UrlEncode(List.generate(48, (_) => rnd.nextInt(256))).replaceAll('=', '');
    final challenge = base64UrlEncode(sha256.convert(ascii.encode(_verifier!)).bytes).replaceAll('=', '');
    return Uri.https('www.dropbox.com', '/oauth2/authorize', {
      'client_id': appKey,
      'response_type': 'code',
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'token_access_type': 'offline',
    });
  }

  /// Tauscht den angezeigten Code gegen einen dauerhaften Zugang (Refresh-Token).
  Future<String> finish(String code) async {
    if (_verifier == null) throw DropboxException(tr('Bitte zuerst „Mit Dropbox verbinden“ drücken.'));
    final res = await http.post(Uri.parse('https://api.dropboxapi.com/oauth2/token'), body: {
      'code': code.trim(),
      'grant_type': 'authorization_code',
      'code_verifier': _verifier!,
      'client_id': appKey,
    });
    if (res.statusCode != 200) {
      // 400: Code falsch, abgelaufen oder schon benutzt.
      if (res.statusCode == 400) throw DropboxException(tr('Der Code passt nicht oder ist abgelaufen. Bitte neu verbinden.'), status: 400);
      throw DropboxException.http(res.statusCode, body: res.body);
    }
    final token = (jsonDecode(res.body) as Map<String, dynamic>)['refresh_token'] as String?;
    if (token == null) throw DropboxException(tr('Dropbox hat keinen dauerhaften Zugang geliefert.'));
    return token;
  }
}

class DropboxRemote implements Remote {
  DropboxRemote({required this.appKey, required this.refreshToken, http.Client? client, this.listCacheFile})
      : _http = client ?? http.Client();
  final String appKey;
  final String refreshToken;

  /// Wo die Dateiliste samt Cursor gemerkt wird (ohne: jedes Mal die ganze Liste holen).
  final Future<File> Function()? listCacheFile;
  RemoteListCache? _listCache;

  /// Cursor der letzten Dateiliste (null ohne gemerkte Liste).
  String? get listCursor => _listCache?.cursor;
  final http.Client _http;
  String? _access;
  DateTime _expires = DateTime(2000);

  /// So lange darf Dropbox für eine Antwort brauchen. Ohne Zeitlimit hing ein Abgleich bei
  /// schlechtem Netz endlos, und jeder weitere Druck auf „Abgleichen“ tat nichts.
  static const answerTimeout = Duration(seconds: 30);

  /// Großzügiges Zeitlimit für das Übertragen von [bytes] (mindestens 1 Minute, dazu etwa 50 KB/s).
  static Duration _transferTimeout(int bytes) => Duration(seconds: 60 + bytes ~/ 50000);

  Future<String> _token() async {
    if (_access != null && DateTime.now().isBefore(_expires)) return _access!;
    final res = await _http.post(Uri.parse('https://api.dropboxapi.com/oauth2/token'), body: {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': appKey,
    }).timeout(answerTimeout);
    // Nur bei 400/401 ist der Zugang wirklich weg. Bei einer Störung hilft neu verbinden nicht.
    if (res.statusCode == 400 || res.statusCode == 401) {
      throw FatalSyncException(DropboxException.http(401).message);
    }
    if (res.statusCode != 200) throw FatalSyncException(DropboxException.http(res.statusCode).message);
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    _access = j['access_token'] as String;
    _expires = DateTime.now().add(Duration(seconds: (j['expires_in'] as int? ?? 14400) - 120));
    return _access!;
  }

  DropboxException _failed(int status, {String path = '', String body = ''}) {
    // Zugriffsschlüssel abgelaufen: beim nächsten Mal einen neuen holen.
    if (status == 401) _access = null;
    return DropboxException.http(status, path: path, body: body);
  }

  /// Dropbox verlangt im Header reines ASCII, Umlaute werden als \uXXXX geschrieben.
  static String _headerJson(Map<String, dynamic> m) {
    final s = jsonEncode(m);
    final b = StringBuffer();
    for (final c in s.codeUnits) {
      if (c > 0x7e) {
        b.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
      } else {
        b.writeCharCode(c);
      }
    }
    return b.toString();
  }

  Future<Map<String, dynamic>> _rpc(String endpoint, Map<String, dynamic>? args) => _retry(() => _rpcOnce(endpoint, args));

  Future<Map<String, dynamic>> _rpcOnce(String endpoint, Map<String, dynamic>? args) async {
    final res = await _http.post(
      Uri.parse('https://api.dropboxapi.com/2/$endpoint'),
      headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
      body: jsonEncode(args),
    ).timeout(answerTimeout);
    if (res.statusCode != 200) throw _failed(res.statusCode, body: res.body);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Belegter und gesamter Speicherplatz des Dropbox-Kontos (braucht die Berechtigung account_info.read).
  Future<SpaceUsage> spaceUsage() async => SpaceUsage.fromApi(await _rpc('users/get_space_usage', null));

  /// Dateiliste der Dropbox. Mit gemerkter Liste werden nur die Änderungen seit dem letzten Mal
  /// abgefragt; [fresh] holt trotzdem die ganze Liste (Knopf „Abgleichen“).
  @override
  Future<List<RemoteFile>> listAll({bool fresh = false}) async {
    final cacheFile = listCacheFile;
    if (cacheFile == null) return RemoteListCache.fullListOnly((e, a) => _rpc(e, a));
    final cache = _listCache ??= RemoteListCache(await cacheFile(), owner: _owner);
    return cache.list((endpoint, args) async {
      try {
        return await _rpc(endpoint, args);
      } on DropboxException catch (e) {
        // 409 bei „continue“: Cursor abgelaufen oder ungültig.
        if (endpoint == 'files/list_folder/continue' && e.status == 409) throw const ListCursorInvalid();
        rethrow;
      }
    }, fresh: fresh);
  }

  /// Kurzer Fingerabdruck der Anmeldung (nicht der Zugang selbst).
  String get _owner => sha1.convert(utf8.encode('$appKey|$refreshToken')).toString().substring(0, 16);

  /// Gemerkte Dateiliste verwerfen.
  Future<void> clearListCache() async {
    final cacheFile = listCacheFile;
    if (cacheFile == null) return;
    await (_listCache ??= RemoteListCache(await cacheFile(), owner: _owner)).clear();
  }

  @override
  Future<void> downloadTo(String path, File target) => _retry(() => _downloadToOnce(path, target));

  @override
  Future<List<int>> download(String path) => _retry(() => _downloadOnce(path));

  @override
  Future<String> upload(String path, File file) => _retry(() => _uploadOnce(path, file));

  @override
  Future<void> delete(String path) => _retry(() => _deleteOnce(path));

  /// Dropbox bremst bei vielen gleichzeitigen Anfragen (429 „zu viele Schreibvorgänge“) oder ist kurz
  /// überlastet (503): dann kurz warten und noch einmal versuchen.
  static Future<T> _retry<T>(Future<T> Function() f) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await f();
      } on DropboxException catch (e) {
        if (attempt >= 4 || (e.status != 429 && e.status != 503)) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * (1 << attempt) + Random().nextInt(400)));
      }
    }
  }

  /// Verbindung schließen (wenn die Anmeldung wechselt).
  void close() => _http.close();

  Future<void> _downloadToOnce(String path, File target) async {
    final req = http.Request('POST', Uri.parse('https://content.dropboxapi.com/2/files/download'))
      ..headers.addAll({'Authorization': 'Bearer ${await _token()}', 'Dropbox-API-Arg': _headerJson({'path': path})});
    final res = await _http.send(req).timeout(answerTimeout);
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw _failed(res.statusCode, path: path);
    }
    final sink = target.openWrite();
    try {
      // Kommt eine Minute lang nichts mehr an, gilt die Verbindung als abgerissen.
      await res.stream.timeout(const Duration(minutes: 1)).pipe(sink);
    } catch (_) {
      await sink.close();
      rethrow;
    }
  }

  Future<List<int>> _downloadOnce(String path) async {
    final res = await _http.post(
      Uri.parse('https://content.dropboxapi.com/2/files/download'),
      headers: {'Authorization': 'Bearer ${await _token()}', 'Dropbox-API-Arg': _headerJson({'path': path})},
    ).timeout(const Duration(minutes: 2));
    if (res.statusCode != 200) throw _failed(res.statusCode, path: path);
    return res.bodyBytes;
  }

  /// Bis zu dieser Größe in einem Rutsch hochladen, darüber in Stücken (Dropbox erlaubt pro Anfrage höchstens 150 MB).
  static const _single = 64 * 1024 * 1024;
  static const _chunk = 32 * 1024 * 1024;

  Future<String> _uploadOnce(String path, File file) async {
    final size = await file.length();
    if (size <= _single) {
      final req = http.StreamedRequest('POST', Uri.parse('https://content.dropboxapi.com/2/files/upload'))
        ..contentLength = size
        ..headers.addAll({
          'Authorization': 'Bearer ${await _token()}',
          'Content-Type': 'application/octet-stream',
          'Dropbox-API-Arg': _headerJson({'path': path, 'mode': 'overwrite', 'mute': true}),
        });
      final limit = _transferTimeout(size);
      final sending = _http.send(req);
      await req.sink.addStream(file.openRead()).timeout(limit);
      await req.sink.close();
      final res = await http.Response.fromStream(await sending.timeout(limit)).timeout(answerTimeout);
      if (res.statusCode != 200) throw _failed(res.statusCode, path: path, body: res.body);
      return (jsonDecode(res.body) as Map<String, dynamic>)['content_hash'] as String;
    }
    // Große Datei (z. B. Video): in Stücken hochladen.
    final raf = await file.open();
    try {
      var offset = 0;
      String? session;
      while (true) {
        final bytes = await raf.read(_chunk);
        final last = offset + bytes.length >= size;
        if (session == null) {
          final j = await _content('files/upload_session/start', {'close': false}, bytes);
          session = j['session_id'] as String;
        } else if (!last) {
          await _content('files/upload_session/append_v2', {
            'cursor': {'session_id': session, 'offset': offset},
            'close': false,
          }, bytes);
        } else {
          final j = await _content('files/upload_session/finish', {
            'cursor': {'session_id': session, 'offset': offset},
            'commit': {'path': path, 'mode': 'overwrite', 'mute': true},
          }, bytes);
          return j['content_hash'] as String;
        }
        offset += bytes.length;
        if (last) {
          // Erstes Stück war schon das letzte (kommt bei dieser Größe nicht vor).
          final j = await _content('files/upload_session/finish', {
            'cursor': {'session_id': session, 'offset': offset},
            'commit': {'path': path, 'mode': 'overwrite', 'mute': true},
          }, const []);
          return j['content_hash'] as String;
        }
      }
    } finally {
      await raf.close();
    }
  }

  Future<Map<String, dynamic>> _content(String endpoint, Map<String, dynamic> arg, List<int> body) async {
    final res = await _http.post(
      Uri.parse('https://content.dropboxapi.com/2/$endpoint'),
      headers: {
        'Authorization': 'Bearer ${await _token()}',
        'Content-Type': 'application/octet-stream',
        'Dropbox-API-Arg': _headerJson(arg),
      },
      body: body,
    ).timeout(_transferTimeout(body.length));
    if (res.statusCode != 200) throw _failed(res.statusCode, body: res.body);
    return res.body.isEmpty || res.body == 'null' ? const {} : jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> _deleteOnce(String path) async {
    final res = await _http.post(
      Uri.parse('https://api.dropboxapi.com/2/files/delete_v2'),
      headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
      body: jsonEncode({'path': path}),
    ).timeout(answerTimeout);
    // 409 = schon weg, das ist in Ordnung
    if (res.statusCode != 200 && res.statusCode != 409) {
      throw _failed(res.statusCode, path: path);
    }
  }
}
