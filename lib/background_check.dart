import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'i18n.dart';
import 'notifications.dart';
import 'store.dart';
import 'sync/dropbox.dart';
import 'sync/sync_service.dart';

/// Handy (Android): Prüfung im Hintergrund, auch wenn die App zu ist.
///
/// Etwa alle 15 Minuten (wenn Netz da ist) holt sie neue Stände aus Dropbox, nur herunterladen, wie der
/// Mini-Kalender am PC. Danach werden die Erinnerungen neu geplant. So klingelt kein Wecker und kommt
/// keine Benachrichtigung für einen Termin, der auf einem anderen Gerät schon abgehakt wurde.
///
/// Läuft die App gerade (oder war sie vor Kurzem offen), tut die Prüfung nichts: Dann gleicht die App selbst ab.
///
/// Sparsam: Zuerst wird nur kurz bei Dropbox nachgefragt, ob sich seit dem letzten Abgleich etwas
/// geändert hat (eine winzige Antwort). Nur dann, oder spätestens alle [_fullEvery] (damit die
/// Erinnerungen weiter vorausgeplant werden), werden die Daten eingelesen.
class BackgroundCheck {
  BackgroundCheck._();

  static const _task = 'abgleich-erinnerungen';

  /// Wann die App zuletzt im Vordergrund war (ms). Die Hintergrundprüfung wartet danach [_quiet] ab.
  static const _activeKey = 'appActiveAt';

  /// Hintergrundprüfung läuft seit (ms), 0 = fertig. Die App wartet beim Öffnen kurz, bis sie fertig ist.
  static const _runningKey = 'backgroundCheckRunning';

  /// Zuletzt hat die Hintergrundprüfung etwas heruntergeladen (ms). Die App liest dann beim Öffnen neu ein.
  static const _changedKey = 'backgroundCheckChanged';

  static const _quiet = Duration(minutes: 10);

  /// Zuletzt komplett geprüft (ms): Daten eingelesen und Erinnerungen neu geplant.
  static const _fullAtKey = 'backgroundCheckFullAt';

  /// Ohne Änderungen in Dropbox wird höchstens so oft alles eingelesen.
  static const _fullEvery = Duration(hours: 6);

  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// Beim App-Start: Hintergrundprüfung anmelden (einmal, bleibt über Neustarts des Handys erhalten).
  static Future<void> register() async {
    if (!supported) return;
    try {
      await Workmanager().initialize(backgroundCheckDispatcher);
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (e) {
      debugPrint('Hintergrundprüfung nicht verfügbar: $e');
    }
  }

  /// Die App ist (noch) im Vordergrund: Hintergrundprüfung bleibt still.
  static Future<void> markActive(SharedPreferences prefs) async {
    if (!supported) return;
    try {
      await prefs.setInt(_activeKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Beim Öffnen der App: eine gerade laufende Prüfung abwarten (höchstens [max]), damit nicht beide
  /// gleichzeitig in den Datenordner schreiben.
  static Future<void> waitIfRunning(SharedPreferences prefs, {Duration max = const Duration(seconds: 20)}) async {
    if (!supported) return;
    final end = DateTime.now().add(max);
    while (DateTime.now().isBefore(end)) {
      await prefs.reload();
      final since = prefs.getInt(_runningKey) ?? 0;
      // Hängengebliebene Markierung (Prüfung abgebrochen) zählt nach 3 Minuten nicht mehr.
      if (since == 0 || DateTime.now().millisecondsSinceEpoch - since > 3 * 60 * 1000) return;
      await Future.delayed(const Duration(milliseconds: 300));
    }
  }

  /// Hat die Hintergrundprüfung seit [sinceMs] etwas heruntergeladen? (Dann neu einlesen.)
  static bool changedSince(SharedPreferences prefs, int sinceMs) => (prefs.getInt(_changedKey) ?? 0) > sinceMs;

  /// Die eigentliche Prüfung (läuft in einer eigenen Flutter-Umgebung ohne Oberfläche).
  static Future<bool> run() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final now = DateTime.now().millisecondsSinceEpoch;
    final active = prefs.getInt(_activeKey) ?? 0;
    if (now - active < _quiet.inMilliseconds) return true;
    final fullAt = prefs.getInt(_fullAtKey) ?? 0;
    if (now - fullAt < _fullEvery.inMilliseconds && now >= fullAt && !await _dropboxChanged(prefs)) return true;
    await prefs.setInt(_runningKey, now);
    try {
      await I18n.load(prefs.getString('language'));
      Intl.defaultLocale = I18n.locale;
      await initializeDateFormatting(I18n.locale);
      final store = AppStore();
      await store.init(widgetMode: true);
      final before = store.loadCount;
      await store.syncFromWidget();
      if (store.loadCount != before) {
        // Etwas geholt? Dann der (evtl. im Hintergrund noch offenen) App Bescheid geben.
        await prefs.setInt(_changedKey, DateTime.now().millisecondsSinceEpoch);
      }
      final reminders = Reminders(store);
      await reminders.initBackground();
      await prefs.setInt(_fullAtKey, now);
      return true;
    } catch (e) {
      debugPrint('Hintergrundprüfung fehlgeschlagen: $e');
      return true; // nicht sofort wiederholen, beim nächsten Mal ist sie ohnehin dran
    } finally {
      await prefs.setInt(_runningKey, 0);
    }
  }
}

/// Gibt es in Dropbox etwas Neues seit dem letzten vollständigen Abgleich? Fragt nur die Änderungen ab.
/// Im Zweifel (Fehler, nicht verbunden mit ausstehendem Abgleich) true, dann prüft die volle Runde.
Future<bool> _dropboxChanged(SharedPreferences prefs) async {
  final appKey = prefs.getString('dropboxAppKey') ?? '';
  final token = prefs.getString('dropboxRefreshToken');
  if (appKey.isEmpty || token == null || !(prefs.getBool('dropboxAutoSync') ?? true)) return false;
  final synced = prefs.getString(SyncService.syncedCursorKey);
  if (synced == null) return true;
  final remote = DropboxRemote(appKey: appKey, refreshToken: token, listCacheFile: SyncService.listCacheFile);
  try {
    await remote.listAll();
    return remote.listCursor != synced;
  } catch (_) {
    return true;
  } finally {
    remote.close();
  }
}

@pragma('vm:entry-point')
void backgroundCheckDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    return BackgroundCheck.run();
  });
}
