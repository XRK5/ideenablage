import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../store.dart';
import 'dropbox.dart';
import 'sync_engine.dart';

/// Verbindet Datenhaltung und Dropbox, merkt sich Status und Zugangsdaten.
class SyncService extends ChangeNotifier {
  SyncService(this.store);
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
    return _remote = DropboxRemote(appKey: appKey, refreshToken: _refreshToken!);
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
          ? 'Für die Speicheranzeige fehlt der Dropbox-Zugriff „account_info.read“.'
          : 'Speicherplatz konnte nicht abgefragt werden.';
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
    if (auth == null) throw DropboxException('Bitte zuerst „Mit Dropbox verbinden“ drücken.');
    final token = await auth.finish(code);
    await store.prefs.setString('dropboxRefreshToken', token);
    _pendingAuth = null;
    notifyListeners();
  }

  Future<void> disconnect() async {
    _remote?.close();
    _remote = null;
    await store.prefs.remove('dropboxRefreshToken');
    await store.prefs.remove('dropboxLastSync');
    await store.prefs.remove('dropboxSpaceUsed');
    await store.prefs.remove('dropboxSpaceAllocated');
    spaceError = null;
    final state = await _stateFile();
    if (await state.exists()) await state.delete();
    notifyListeners();
  }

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

  /// Vorgemerktes sofort abgleichen (Speichern-Knopf im Storyboard), auch wenn noch etwas offen ist.
  void flush() {
    if (!_pending || !connected || !autoSync) return;
    _autoTimer?.cancel();
    unawaited(sync());
  }

  void _schedule() {
    _autoTimer?.cancel();
    if (!_pending || _openEditors > 0 || !connected || !autoSync) return;
    _autoTimer = Timer(autoDelay, () => sync());
  }

  /// Gleicht mit Dropbox ab (Knopf, App-Start oder automatisch nach Änderungen).
  Future<void> sync() async {
    if (!connected || store.swappingData) return;
    if (store.formatTooNew) {
      lastError = 'Die Daten stammen von einer neueren Version der App. Bitte aktualisiere die App auf diesem Gerät, '
          'erst dann wird wieder abgeglichen.';
      notifyListeners();
      return;
    }
    // Läuft schon: Vorgemerktes wird danach abgeglichen (siehe finally).
    if (syncing) return;
    _autoTimer?.cancel();
    _pending = false;
    syncing = true;
    lastError = null;
    var hardError = false;
    notifyListeners();
    try {
      final remote = _remoteFor();
      final engine = SyncEngine(root: store.root, stateFile: await _stateFile(), remote: remote);
      final result = await engine.run();
      lastResult = result.toString();
      await store.prefs.setInt('dropboxLastSync', DateTime.now().millisecondsSinceEpoch);
      // Nur neu einlesen, wenn sich hier etwas geändert hat (reines Hochladen ändert nichts auf dem Gerät).
      if (result.downloaded + result.deletedLocal > 0) await store.reload();
      if (result.failed.isNotEmpty) {
        lastError = '${result.failed.length == 1 ? 'Eine Datei konnte' : '${result.failed.length} Dateien konnten'} '
            'nicht abgeglichen werden, alles andere ist aktuell:\n${result.failed.take(3).join('\n')}';
      }
      // Speicherplatz höchstens einmal pro Stunde abfragen.
      if (_spaceAt == null || DateTime.now().difference(_spaceAt!) > const Duration(hours: 1)) {
        await refreshSpace(remote);
      }
    } on SocketException {
      lastError = 'Keine Internetverbindung.';
      hardError = true;
      _pending = true;
    } catch (e) {
      lastError = e.toString();
      hardError = true;
      debugPrint('Sync-Fehler: $e');
      _pending = true; // beim nächsten Anlass erneut versuchen
    } finally {
      syncing = false;
      notifyListeners();
      // Während des Abgleichs Geändertes gleich hinterher abgleichen.
      if (_pending && !hardError) _schedule();
    }
  }
}
