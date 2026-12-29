import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../store.dart';
import '../app_info.dart';
import 'crypto.dart';
import 'dropbox.dart';
import 'sync_engine.dart';
import '../errors.dart';
import '../i18n.dart';

/// Verbindet Datenhaltung und Dropbox, merkt sich Status und Zugangsdaten.
class SyncService extends ChangeNotifier {
  SyncService(this.store) {
    _keyReady = _loadKey();
  }
  final AppStore store;

  bool syncing = false;
  String? lastError;
  String? lastResult;
  DropboxAuth? _pendingAuth;

  String get appKey => store.prefs.getString('dropboxAppKey') ?? '';
  String? get _refreshToken => store.prefs.getString('dropboxRefreshToken');
  bool get connected => appKey.isNotEmpty && _refreshToken != null;
  /// Automatisch abgleichen: beim Start und nach Änderungen.
  bool get autoSync => store.prefs.getBool('dropboxAutoSync') ?? true;
  set autoSync(bool v) {
    store.prefs.setBool('dropboxAutoSync', v);
    if (v) {
      _schedule();
    } else {
      _autoTimer?.cancel();
    }
    notifyListeners();
  }

  /// Zuletzt bekannter Dropbox-Speicherplatz (wird bei jedem Abgleich aktualisiert).
  SpaceUsage? get space {
    final used = store.prefs.getInt('dropboxSpaceUsed');
    final all = store.prefs.getInt('dropboxSpaceAllocated');
    return used == null || all == null ? null : SpaceUsage(used, all);
  }

  /// Warum der Speicherplatz nicht abgefragt werden konnte (z. B. fehlende Berechtigung).
  String? spaceError;

  DateTime? _spaceAt;

  /// Eine Verbindung für alle Abgleiche: so wird die Anmeldung (gilt 4 Stunden) wiederverwendet.
  DropboxRemote? _remote;
  DropboxRemote _remoteFor() {
    final r = _remote;
    if (r != null && r.appKey == appKey && r.refreshToken == _refreshToken) return r;
    r?.close();
    return _remote = DropboxRemote(appKey: appKey, refreshToken: _refreshToken!, listCacheFile: listCacheFile);
  }

  /// Fragt den freien Dropbox-Speicher ab. Fehler stören den Abgleich nicht.
  Future<void> refreshSpace([DropboxRemote? remote]) async {
    if (!connected) return;
    _spaceAt = DateTime.now();
    try {
      final s = await (remote ?? _remoteFor()).spaceUsage();
      await store.prefs.setInt('dropboxSpaceUsed', s.used);
      await store.prefs.setInt('dropboxSpaceAllocated', s.allocated);
      spaceError = null;
    } catch (e) {
      final text = e.toString();
      spaceError = text.contains('missing_scope') || text.contains('account_info.read')
          ? tr('Für die Speicheranzeige fehlt der Dropbox-Zugriff „account_info.read“.')
          : tr('Speicherplatz konnte nicht abgefragt werden.');
      debugPrint('Speicherplatz-Fehler: $e');
    }
    notifyListeners();
  }

  DateTime? get lastSync {
    final ms = store.prefs.getInt('dropboxLastSync');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Schritt 1 der Anmeldung: gibt die Adresse zurück, die im Browser geöffnet wird.
  Uri startConnect(String key) {
    store.prefs.setString('dropboxAppKey', key.trim());
    _pendingAuth = DropboxAuth(key.trim());
    return _pendingAuth!.authorizeUrl();
  }

  /// Schritt 2: den von Dropbox angezeigten Code eintragen.
  Future<void> finishConnect(String code) async {
    final auth = _pendingAuth;
    if (auth == null) throw DropboxException(tr('Bitte zuerst „Mit Dropbox verbinden“ drücken.'));
    final token = await auth.finish(code);
    await store.prefs.setString('dropboxRefreshToken', token);
    _pendingAuth = null;
    notifyListeners();
  }

  /// Liegen in Dropbox schon Inhalte (Ideen, Termine oder Boards)? Für die Frage beim ersten Verbinden.
  Future<bool> dropboxHasContent() async {
    final list = await _remoteFor().listAll();
    return list.any((f) {
      final path = f.path.toLowerCase();
      return path.startsWith('/entries/') || path.startsWith('/events/') || path.startsWith('/boards/');
    });
  }

  Future<void> disconnect() async {
    _remote?.close();
    _remote = null;
    await store.prefs.remove('dropboxRefreshToken');
    await store.prefs.remove('dropboxLastSync');
    await store.prefs.remove('dropboxSpaceUsed');
    await store.prefs.remove('dropboxSpaceAllocated');
    spaceError = null;
    await store.prefs.remove(syncedCursorKey);
    final state = await _stateFile();
    if (await state.exists()) await state.delete();
    try {
      final list = await listCacheFile();
      if (await list.exists()) await list.delete();
    } catch (_) {}
    await _dropKey();
    needsPassword = false;
    notifyListeners();
  }

  /// Gemerkte Dropbox-Dateiliste (damit nur Änderungen abgefragt werden).
  static Future<File> listCacheFile() async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'dropbox_liste.json'));

  /// Cursor der Dropbox-Liste beim letzten vollständigen Abgleich (für die Hintergrundprüfung:
  /// Ist der Cursor noch derselbe, hat sich in Dropbox nichts geändert).
  static const syncedCursorKey = 'dropboxSyncedCursor';

  Future<File> _stateFile() async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'sync_state.json'));

  // ---- Automatischer Abgleich nach Änderungen ----
  /// Wartezeit nach der letzten Änderung, damit mehrere Änderungen in einem Rutsch abgeglichen werden.
  static const autoDelay = Duration(seconds: 5);
  int _openEditors = 0;
  bool _pending = false;
  Timer? _autoTimer;

  /// Wird bei jeder gespeicherten Änderung aufgerufen. Solange eine Idee offen ist, wird nur vorgemerkt.
  void markChanged() {
    _pending = true;
    _schedule();
  }

  /// Eine Idee wurde zum Bearbeiten geöffnet: bis zum Schließen nicht abgleichen.
  void editorOpened() {
    _openEditors++;
    _autoTimer?.cancel();
  }

  /// Die Idee wurde geschlossen (und gespeichert): vorgemerkte Änderungen gleich abgleichen.
  void editorClosed() {
    if (_openEditors > 0) _openEditors--;
    _schedule();
  }

  /// App geht in den Hintergrund (Handy): Vorgemerktes sofort abgleichen, auch bei offener Idee.
  void appPaused() {
    if (!_pending || !connected || !autoSync) return;
    _autoTimer?.cancel();
    // Kurz warten, damit das automatische Speichern der offenen Idee (600 ms) noch durchläuft.
    _autoTimer = Timer(const Duration(seconds: 1), () => sync());
  }

  /// Neuere Stände anderer Geräte holen, bevor hier weitergearbeitet wird (Storyboard öffnen,
  /// zurück in die App). Nur mit automatischem Abgleich und höchstens alle [minGap].
  void pullIfStale({Duration minGap = const Duration(minutes: 2)}) {
    if (!connected || !autoSync || syncing) return;
    final ms = store.prefs.getInt('dropboxLastSync');
    if (ms != null && DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)) < minGap) return;
    unawaited(sync());
  }

  /// Vorgemerktes sofort abgleichen (Speichern-Knopf im Storyboard), auch wenn noch etwas offen ist.
  void flush() {
    if (!_pending || !connected || !autoSync) return;
    _autoTimer?.cancel();
    unawaited(sync());
  }

  /// Vor dem Beenden (Update): laufenden Abgleich abwarten und Vorgemerktes noch hochladen.
  Future<void> finishPending() async {
    final running = _running;
    if (_pending && connected && autoSync) {
      _autoTimer?.cancel();
      await sync();
    } else if (running != null) {
      await running;
    }
  }

  void _schedule() {
    _autoTimer?.cancel();
    if (!_pending || _openEditors > 0 || !connected || !autoSync) return;
    _autoTimer = Timer(autoDelay, () => sync());
  }

  /// Gleicht mit Dropbox ab (Knopf, App-Start oder automatisch nach Änderungen).
  /// Gibt false zurück, wenn der Abgleich nicht (vollständig) geklappt hat.
  /// [reloadAlways]: danach auf jeden Fall neu von der Platte lesen (Knopf „Synchronisieren“), auch
  /// wenn nichts heruntergeladen wurde. So erscheinen auch Dateien, die schon da, aber nicht geladen sind.
  Future<bool> sync({bool reloadAlways = false}) async {
    // Ohne Kennung des Datenordners (oder solange er fehlt) nie abgleichen: Sonst könnte ein leerer
    // Ordner als „alles gelöscht“ gelten.
    if (!connected || store.swappingData || _cryptBusy || store.folderId == null || store.dataFolderMissing.value) {
      return false;
    }
    // Läuft schon ein Abgleich, erst abwarten und danach neu abgleichen: Was das andere Gerät
    // inzwischen hochgeladen hat, soll auch ankommen (früher kam sofort die alte Meldung zurück).
    final running = _running;
    if (running != null) {
      await running;
      final again = _running;
      if (again != null) return again; // ein anderer Aufruf hat schon neu angefangen
    }
    final run = _sync(reloadAlways: reloadAlways);
    _running = run;
    try {
      return await run;
    } finally {
      if (identical(_running, run)) _running = null;
    }
  }

  Future<bool>? _running;

  /// Ein Abgleich hat Dateien geholt, das Neu-Einlesen ist aber fehlgeschlagen: beim nächsten nachholen.
  bool _reloadOwed = false;

  // ---- Protokoll ----
  /// Die letzten Abgleiche dieses Geräts (neueste zuerst), für die Fehlersuche.
  List<SyncLogEntry> get log {
    final raw = store.prefs.getString('syncLog');
    if (raw == null) return const [];
    try {
      return [for (final j in (jsonDecode(raw) as List).cast<Map<String, dynamic>>()) SyncLogEntry.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }

  static const _logMax = 40;

  Future<void> _addLog(SyncLogEntry e) async {
    final list = [e, ...log].take(_logMax).map((x) => x.toJson()).toList();
    await store.prefs.setString('syncLog', jsonEncode(list));
  }

  Future<bool> _sync({bool reloadAlways = false}) async {
    await _keyReady;
    if (store.folderId == null || store.dataFolderMissing.value) return false;
    if (store.formatTooNew) {
      lastError = tr('Daten von einer neueren App-Version. Bitte App aktualisieren, dann wird wieder abgeglichen.');
      notifyListeners();
      return false;
    }
    // Läuft schon: Vorgemerktes wird danach abgeglichen (siehe finally).
    if (syncing) return false;
    _autoTimer?.cancel();
    _pending = false;
    syncing = true;
    lastError = null;
    var hardError = false;
    notifyListeners();
    final started = DateTime.now();
    SyncResult? done;
    SyncEngine? engine;
    try {
      final remote = _remoteFor();
      // Knopf „Abgleichen“: zur Sicherheit die ganze Liste holen, sonst nur die Änderungen.
      final list = await remote.listAll(fresh: reloadAlways);
      if (!await _checkKey(remote, list)) {
        lastError = tr('Die Dropbox-Daten sind verschlüsselt. Bitte Passwort eingeben (Einstellungen).');
        hardError = true;
        return false;
      }
      final key = _key;
      engine = SyncEngine(
        root: store.root,
        stateFile: await _stateFile(),
        remote: remote,
        codec: key == null ? null : CryptoCodec(key.master, key.keyId, tempDir: Directory(p.join(store.cacheDir.path, 'sync'))),
        folderId: store.folderId,
        adoptLegacyFolder: store.folderIdLegacy,
        // Der Mini-Kalender holt nur neue Stände und verändert Dropbox nie.
        downloadOnly: store.widgetMode,
      );
      final result = await engine.run(remoteList: list);
      done = result;
      lastResult = result.toString();
      await store.prefs.setInt('dropboxLastSync', DateTime.now().millisecondsSinceEpoch);
      final cursor = remote.listCursor;
      if (result.failed.isEmpty && cursor != null) {
        await store.prefs.setString(syncedCursorKey, cursor);
      } else {
        await store.prefs.remove(syncedCursorKey);
      }
      // Nur neu einlesen, wenn sich hier etwas geändert hat (reines Hochladen ändert nichts auf dem Gerät).
      // Steht von einem abgebrochenen Abgleich noch Heruntergeladenes aus, jetzt nachholen.
      if (result.downloaded + result.deletedLocal > 0 || _reloadOwed || reloadAlways) {
        await store.reload();
        _reloadOwed = false;
      }
      if (result.failed.isNotEmpty) {
        lastError = '${countLabel(result.failed.length, tr('1 Datei nicht abgeglichen, der Rest ist aktuell:'), tr('{n} Dateien nicht abgeglichen, der Rest ist aktuell:'))}'
            '\n${result.failed.take(3).join('\n')}';
      }
      // Speicherplatz höchstens einmal pro Stunde abfragen. Stand beim letzten Mal ein Fehler da
      // (z. B. schlechte Verbindung), nach dem erfolgreichen Abgleich gleich neu fragen.
      if (_spaceAt == null || spaceError != null || DateTime.now().difference(_spaceAt!) > const Duration(hours: 1)) {
        await refreshSpace(remote);
      }
      return result.failed.isEmpty;
    } on SocketException {
      lastError = tr('Keine Internetverbindung.');
      hardError = true;
      _pending = true;
    } on TimeoutException {
      lastError = tr('Dropbox antwortet nicht. Bitte später nochmal abgleichen.');
      hardError = true;
      _pending = true;
    } catch (e) {
      lastError = friendlyError(e);
      hardError = true;
      debugPrint('Sync-Fehler: $e');
      _pending = true; // beim nächsten Anlass erneut versuchen
    } finally {
      // Abgebrochen, nachdem schon Dateien heruntergeladen wurden: trotzdem neu einlesen, sonst zeigt
      // die App sie nicht an und der nächste Abgleich meldet „Alles aktuell“ (Dateien sind ja da).
      final partial = engine?.result;
      if (done == null && partial != null && partial.downloaded + partial.deletedLocal > 0) {
        try {
          await store.reload();
        } catch (e) {
          _reloadOwed = true;
          debugPrint('Neu einlesen fehlgeschlagen: $e');
        }
      }
      syncing = false;
      final r = done ?? partial;
      await _addLog(SyncLogEntry(
        at: started,
        seconds: DateTime.now().difference(started).inMilliseconds / 1000,
        uploaded: r?.uploaded ?? 0,
        downloaded: r?.downloaded ?? 0,
        deleted: (r?.deletedLocal ?? 0) + (r?.deletedRemote ?? 0),
        conflicts: r?.conflicts ?? 0,
        failed: r?.failed.length ?? 0,
        error: done == null || r!.failed.isNotEmpty ? lastError : null,
      ));
      notifyListeners();
      // Während des Abgleichs Geändertes gleich hinterher abgleichen.
      if (_pending && !hardError) _schedule();
    }
    return false;
  }

  // ---- Verschlüsselung der Dropbox-Kopie ----

  _Key? _key;
  late Future<void> _keyReady;
  bool _cryptBusy = false;

  /// Die Dropbox-Kopie wird verschlüsselt (Schlüssel liegt auf diesem Gerät).
  bool get encrypted => _key != null;

  /// Die Dropbox ist verschlüsselt, aber dieses Gerät kennt das Passwort noch nicht.
  bool needsPassword = false;
  KeyFile? _remoteKeyFile;

  Future<File> _keyFile() async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'crypt_key.json'));

  /// Schlüssel neu von der Platte lesen (Mini-Kalender: die große App kann ihn inzwischen geändert haben).
  Future<void> reloadKey() {
    _key = null;
    return _keyReady = _loadKey();
  }

  Future<void> _loadKey() async {
    try {
      final f = await _keyFile();
      if (await f.exists()) {
        _key = _Key.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Schlüssel nicht lesbar: $e');
    }
  }

  Future<void> _saveKey(Uint8List master, KeyFile kf) async {
    final key = _Key(master, kf.encode());
    final f = await _keyFile();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(key.toJson()));
    await tmp.rename(f.path);
    _key = key;
    needsPassword = false;
    _remoteKeyFile = null;
  }

  Future<void> _dropKey() async {
    _key = null;
    final f = await _keyFile();
    if (await f.exists()) await f.delete();
  }

  static const _keyPath = '/$keyFileName';

  Future<void> _uploadKeyFile(Remote remote, KeyFile kf) async {
    final parent = await Directory(p.join(store.cacheDir.path, 'sync')).create(recursive: true);
    final dir = await parent.createTemp('key');
    try {
      final f = File(p.join(dir.path, keyFileName));
      await f.writeAsString(kf.encode());
      await remote.upload(_keyPath, f);
    } finally {
      await dir.delete(recursive: true);
    }
  }

  /// Passt den Schlüssel dieses Geräts an die Dropbox an. false: Passwort nötig, nicht abgleichen.
  Future<bool> _checkKey(Remote remote, List<RemoteFile> list) async {
    RemoteFile? remoteKey;
    for (final r in list) {
      if (r.path.toLowerCase() == _keyPath) remoteKey = r;
    }
    final key = _key;
    if (remoteKey == null) {
      needsPassword = false;
      _remoteKeyFile = null;
      if (key == null) return true;
      final others = list.where((r) => r.path.toLowerCase() != '/format.json');
      if (others.isEmpty) {
        // Dropbox ist leer (z. B. Ordner gelöscht): Schlüssel wieder hochladen, weiter verschlüsselt.
        // (Der Mini-Kalender verändert Dropbox nie, das macht dann die große App.)
        if (!store.widgetMode) await _uploadKeyFile(remote, KeyFile.parse(key.keyFileJson));
      } else {
        // Auf einem anderen Gerät ausgeschaltet.
        await _dropKey();
      }
      return true;
    }
    if (key != null && remoteKey.hash == dropboxContentHash(utf8.encode(key.keyFileJson))) return true;
    final kf = KeyFile.parse(utf8.decode(await remote.download(remoteKey.path)));
    if (key != null && kf.keyId == key.keyId) {
      // Passwort wurde auf einem anderen Gerät geändert: Schlüssel bleibt gleich.
      await _saveKey(key.master, kf);
      return true;
    }
    // Neu verschlüsselt (anderer Schlüssel) oder dieses Gerät kennt ihn noch nicht.
    if (key != null) await _dropKey();
    _remoteKeyFile = kf;
    needsPassword = true;
    return false;
  }

  Future<T> _exclusive<T>(Future<T> Function() body) async {
    while (syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    _cryptBusy = true;
    _autoTimer?.cancel();
    notifyListeners();
    try {
      return await body();
    } finally {
      _cryptBusy = false;
      notifyListeners();
    }
  }

  bool get cryptBusy => _cryptBusy;

  /// Schaltet die Verschlüsselung ein. [recoveryCode] wurde vorher angezeigt und notiert.
  Future<void> enableEncryption(String password, String recoveryCode) => _exclusive(() async {
        await _keyReady;
        if (_key != null) return;
        // Erst alles abgleichen, damit nichts verloren geht.
        if (!await _sync()) throw CryptoException(lastError ?? tr('Abgleich fehlgeschlagen.'));
        if (needsPassword) throw CryptoException(tr('Die Dropbox ist schon verschlüsselt. Bitte Passwort eingeben.'));
        await store.autoBackups.create(store.root.path, tr('Vor dem Verschlüsseln'));
        final master = randomBytes(32);
        final kf = await createKeyFileInBackground(master, password, recoveryCode);
        await _uploadKeyFile(_remoteFor(), kf);
        await _saveKey(master, kf);
        // Ältere App-Versionen können verschlüsselte Dateien nicht lesen: sie gleichen ab jetzt nicht mehr ab.
        await store.raiseDataFormat(encryptedDataFormat);
        await _sync();
      });

  /// Entsperrt dieses Gerät mit dem Passwort. false: falsches Passwort.
  Future<bool> unlock(String password) => _exclusive(() async {
        final kf = _remoteKeyFile;
        if (kf == null) return true;
        final master = await unlockInBackground(kf, password);
        if (master == null) return false;
        await _saveKey(master, kf);
        lastError = null;
        await _sync();
        return true;
      });

  /// Passwort vergessen: mit dem Wiederherstellungs-Code entsperren und ein neues Passwort setzen.
  Future<bool> recover(String code, String newPassword) => _exclusive(() async {
        final kf = _remoteKeyFile;
        if (kf == null) return true;
        final master = kf.unlockWithRecovery(code);
        if (master == null) return false;
        final updated = await withPasswordInBackground(kf, master, newPassword);
        await _uploadKeyFile(_remoteFor(), updated);
        await _saveKey(master, updated);
        lastError = null;
        await _sync();
        return true;
      });

  /// Neues Passwort. Der Wiederherstellungs-Code bleibt gültig, die Dateien bleiben wie sie sind.
  Future<void> changePassword(String newPassword) => _exclusive(() async {
        final key = _key;
        if (key == null) return;
        final kf = KeyFile.parse(key.keyFileJson);
        final updated = await withPasswordInBackground(kf, key.master, newPassword);
        await _uploadKeyFile(_remoteFor(), updated);
        await _saveKey(key.master, updated);
      });

  /// Prüft das Passwort (vor dem Ausschalten).
  Future<bool> checkPassword(String password) async {
    final key = _key;
    if (key == null) return false;
    final kf = KeyFile.parse(key.keyFileJson);
    return await unlockInBackground(kf, password) != null;
  }

  /// Schaltet die Verschlüsselung aus: alles wird wieder lesbar in die Dropbox geladen.
  Future<void> disableEncryption() => _exclusive(() async {
        if (_key == null) return;
        if (!await _sync()) throw CryptoException(lastError ?? tr('Abgleich fehlgeschlagen.'));
        await _remoteFor().delete(_keyPath);
        await _dropKey();
        await _sync();
      });
}

/// Hauptschlüssel auf diesem Gerät, dazu die zuletzt bekannte `crypt.json`.
/// Die Daten auf dem Gerät sind ohnehin lesbar, daher liegt der Schlüssel als Datei im App-Ordner.
class _Key {
  _Key(this.master, this.keyFileJson);
  final Uint8List master;
  final String keyFileJson;
  String get keyId => KeyFile.parse(keyFileJson).keyId;

  factory _Key.fromJson(Map<String, dynamic> j) =>
      _Key(base64Decode(j['master'] as String), j['keyFile'] as String);
  Map<String, dynamic> toJson() => {'master': base64Encode(master), 'keyFile': keyFileJson};
}

/// Ein Eintrag im Sync-Protokoll (nur auf diesem Gerät gespeichert).
class SyncLogEntry {
  SyncLogEntry({
    required this.at,
    required this.seconds,
    this.uploaded = 0,
    this.downloaded = 0,
    this.deleted = 0,
    this.conflicts = 0,
    this.failed = 0,
    this.error,
  });
  final DateTime at;
  final double seconds;
  final int uploaded, downloaded, deleted, conflicts, failed;
  final String? error;

  bool get ok => error == null;

  Map<String, dynamic> toJson() => {
        'at': at.toUtc().toIso8601String(),
        's': seconds,
        'up': uploaded,
        'down': downloaded,
        'del': deleted,
        'conf': conflicts,
        'fail': failed,
        if (error != null) 'err': error,
      };

  factory SyncLogEntry.fromJson(Map<String, dynamic> j) => SyncLogEntry(
        at: DateTime.tryParse(j['at'] as String? ?? '')?.toLocal() ?? DateTime(2000),
        seconds: (j['s'] as num? ?? 0).toDouble(),
        uploaded: j['up'] as int? ?? 0,
        downloaded: j['down'] as int? ?? 0,
        deleted: j['del'] as int? ?? 0,
        conflicts: j['conf'] as int? ?? 0,
        failed: j['fail'] as int? ?? 0,
        error: j['err'] as String?,
      );
}
