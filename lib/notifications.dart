import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'models.dart';
import 'store.dart';
import 'i18n.dart';

/// Erinnerungen als Push-Benachrichtigung.
///
/// Android: Das System plant die Benachrichtigungen, sie kommen auch bei geschlossener App.
/// Windows: ebenso vom System geplant (klappt das nicht, wie unter Linux).
/// Linux: Solange die App läuft, prüft sie alle 30 Sekunden, ob etwas fällig ist.
class Reminders {
  Reminders(this.store);
  final AppStore store;
  final _plugin = FlutterLocalNotificationsPlugin();
  Timer? _timer;
  bool _ready = false;

  static final _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'erinnerungen',
      tr('Erinnerungen'),
      channelDescription: tr('Erinnerungen an Termine und Ideen'),
      importance: Importance.high,
      priority: Priority.high,
    ),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  /// Kennung für Windows-Benachrichtigungen (fest, nie ändern: sonst erscheint die App doppelt in den
  /// Windows-Einstellungen unter „Benachrichtigungen“).
  static const windowsAppId = 'Ideenablage.Ideenablage';
  static const _windowsGuid = '6b2f3c1e-8d4a-4e7b-9f21-5a3c7d9e0b14';

  /// Plant das System die Erinnerungen (auch bei geschlossener App)?
  bool _systemPlans = false;

  Future<void> init() async {
    try {
      tzdata.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation('Europe/Berlin'));
      } catch (_) {}
      _ready = await _plugin.initialize(
            settings: InitializationSettings(
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
              linux: LinuxInitializationSettings(defaultActionName: tr('Öffnen')),
              windows: const WindowsInitializationSettings(
                appName: 'Ideenablage',
                appUserModelId: windowsAppId,
                guid: _windowsGuid,
              ),
            ),
          ) ??
          false;
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint('Benachrichtigungen nicht verfügbar: $e');
      _ready = false;
    }
    _systemPlans = _ready && (Platform.isAndroid || Platform.isWindows);
    store.addListener(_scheduleSoon);
    await reschedule();
    if (!_systemPlans) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _checkDue());
      _checkDue();
    }
  }

  Timer? _debounce;
  void _scheduleSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), reschedule);
  }

  /// Alle anstehenden Erinnerungen (Zeitpunkt, Titel, Text).
  List<(DateTime, String, String)> _upcoming() {
    final list = <(DateTime, String, String)>[];
    for (final e in store.entries) {
      if (e.reminderAt != null && !e.done) list.add((e.reminderAt!, e.title.isEmpty ? tr('Erinnerung') : e.title, tr('Erinnerung an deine Idee')));
    }
    final now = DateTime.now();
    for (final ev in store.events) {
      if (ev.reminderMinutes == null) continue;
      final when = ev.allDay ? 'heute' : tr('um {0}:{1} Uhr', {'0': ev.start.hour.toString().padLeft(2, '0'), '1': ev.start.minute.toString().padLeft(2, '0')});
      final where = ev.location.trim().isEmpty ? '' : ' · ${ev.location.trim()}';
      // Serien: die Termine der nächsten 60 Tage (und der letzten 12 Stunden zum Nachholen).
      final starts = ev.isSeries
          ? occurrences(ev.start, ev.repeat, now.subtract(const Duration(days: 1)), now.add(const Duration(days: 60)),
              skip: ev.exDates.toSet())
          : [ev.start];
      for (final s in starts) {
        // Schon Erledigtes braucht keine Erinnerung mehr.
        if (ev.isDoneOn(s)) continue;
        final base = ev.allDay ? DateTime(s.year, s.month, s.day, 9) : s;
        list.add((base.subtract(Duration(minutes: ev.reminderMinutes!)), ev.title, tr('Termin {when}{where}', {'when': when, 'where': where})));
      }
    }
    list.sort((a, b) => a.$1.compareTo(b.$1));
    return list;
  }

  /// Was zuletzt geplant wurde: Nur wenn sich die Erinnerungen ändern, wird neu geplant
  /// (nicht bei jeder Änderung irgendwo in der App).
  String? _planned;
  bool? _exact;

  Future<void> reschedule() async {
    if (!_ready || !_systemPlans) return;
    try {
      final now = DateTime.now();
      final list = _upcoming().where((r) => r.$1.isAfter(now)).take(60).toList();
      final signature = list.map((r) => '${r.$1.millisecondsSinceEpoch}|${r.$2}|${r.$3}').join('\n');
      if (signature == _planned) return;
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      // Pünktlich auf die Minute, auch im Energiesparmodus (Kalender-Apps dürfen das).
      _exact ??= await android?.canScheduleExactNotifications() ?? false;
      await _plugin.cancelAll();
      var id = 1;
      for (final r in list) {
        await _plugin.zonedSchedule(
          id: id++,
          title: r.$2,
          body: r.$3,
          scheduledDate: tz.TZDateTime.from(r.$1, tz.local),
          notificationDetails: _details,
          androidScheduleMode: _exact! ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
      _planned = signature;
      // Windows meldet nicht, wenn es eine Erinnerung ablehnt: nachzählen. Fehlen sie, prüft die App selbst.
      if (Platform.isWindows && list.isNotEmpty && (await plannedCount() ?? 0) == 0) {
        throw StateError('Windows hat keine Erinnerung angenommen');
      }
    } catch (e) {
      debugPrint('Planen fehlgeschlagen: $e');
      // Windows: Kann das System nicht planen, prüft die App selbst (wie unter Linux).
      if (Platform.isWindows && _timer == null) {
        _systemPlans = false;
        _timer = Timer.periodic(const Duration(seconds: 30), (_) => _checkDue());
      }
    }
  }

  DateTime? _lastCheck;
  DateTime _lastSaved = DateTime(2000);

  Future<void> _checkDue() async {
    final now = DateTime.now();
    final lastMs = await _readLastCheck();
    // Nach längerer Pause höchstens 12 Stunden nachholen.
    var last = _lastCheck ?? (lastMs == null ? now : DateTime.fromMillisecondsSinceEpoch(lastMs));
    final floor = now.subtract(const Duration(hours: 12));
    if (last.isBefore(floor)) last = floor;
    var id = 1000;
    var shown = false;
    for (final r in _upcoming()) {
      if (r.$1.isAfter(last) && !r.$1.isAfter(now)) {
        await showNow(r.$2, r.$3, id: id++);
        shown = true;
      }
    }
    _lastCheck = now;
    // Nicht alle 30 Sekunden die Einstellungsdatei schreiben: nur nach einer Erinnerung oder alle 10 Minuten.
    if (shown || now.difference(_lastSaved) > const Duration(minutes: 10)) {
      _lastSaved = now;
      await _writeLastCheck(now.millisecondsSinceEpoch);
    }
  }

  /// Der Mini-Kalender teilt die Einstellungsdatei mit der großen App und schreibt sie deshalb nie
  /// (sonst könnte er deren Änderungen überschreiben). Seinen letzten Prüfzeitpunkt merkt er sich eigens.
  File get _miniCheckFile => File(p.join(store.cacheDir.path, '..', 'minikalender_erinnerungen.txt'));

  Future<int?> _readLastCheck() async {
    if (!store.widgetMode) return store.prefs.getInt('lastReminderCheck');
    try {
      return int.tryParse((await _miniCheckFile.readAsString()).trim());
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeLastCheck(int ms) async {
    if (!store.widgetMode) {
      await store.prefs.setInt('lastReminderCheck', ms);
      return;
    }
    try {
      await _miniCheckFile.writeAsString('$ms');
    } catch (_) {}
  }

  /// Vom System geplante Erinnerungen (null: hier plant das System nicht).
  Future<int?> plannedCount() async {
    if (!_ready || !_systemPlans) return null;
    try {
      return (await _plugin.pendingNotificationRequests()).length;
    } catch (_) {
      return null;
    }
  }

  /// Testet das Planen: Benachrichtigung in einer Minute, auch wenn die App dann geschlossen ist.
  /// true, wenn das System sie angenommen hat.
  Future<bool> scheduleTest(String title, String body) async {
    if (!_ready || !_systemPlans) return false;
    const id = 900;
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.now(tz.local).add(const Duration(minutes: 1)),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return (await _plugin.pendingNotificationRequests()).any((r) => r.id == id);
    } catch (e) {
      debugPrint('Test planen fehlgeschlagen: $e');
      return false;
    }
  }

  /// Plant das System die Erinnerungen (auch bei geschlossener App)?
  bool get systemPlans => _systemPlans;

  Future<void> showNow(String title, String body, {int id = 999}) async {
    if (!_ready) return;
    try {
      await _plugin.show(id: id, title: title, body: body, notificationDetails: _details);
    } catch (e) {
      debugPrint('Anzeigen fehlgeschlagen: $e');
    }
  }

  void dispose() {
    _timer?.cancel();
    store.removeListener(_scheduleSoon);
  }
}
