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
  bool get autoSync => store.prefs.getBool('dropboxAutoSync') ?? true;
  set autoSync(bool v) {
    store.prefs.setBool('dropboxAutoSync', v);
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
    await store.prefs.remove('dropboxRefreshToken');
    await store.prefs.remove('dropboxLastSync');
    final state = await _stateFile();
    if (await state.exists()) await state.delete();
    notifyListeners();
  }

  Future<File> _stateFile() async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'sync_state.json'));

  Future<void> sync() async {
    if (syncing || !connected) return;
    syncing = true;
    lastError = null;
    notifyListeners();
    try {
      final engine = SyncEngine(
        root: store.root,
        stateFile: await _stateFile(),
        remote: DropboxRemote(appKey: appKey, refreshToken: _refreshToken!),
      );
      final result = await engine.run();
      lastResult = result.toString();
      await store.prefs.setInt('dropboxLastSync', DateTime.now().millisecondsSinceEpoch);
      if (!result.nothingChanged) await store.reload();
    } on SocketException {
      lastError = 'Keine Internetverbindung.';
    } catch (e) {
      lastError = e.toString();
      debugPrint('Sync-Fehler: $e');
    } finally {
      syncing = false;
      notifyListeners();
    }
  }
}
