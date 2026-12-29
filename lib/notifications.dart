import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:intl/intl.dart' show DateFormat;
import 'package:path/path.dart' as p;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'models.dart';
import 'store.dart';
import 'sync/process_locks.dart';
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

  /// Termine „Als Wecker“ (nur Android): eigener Kanal mit Weckerton, klingelt bis man reagiert,
  /// wird über die Wecker-Schnittstelle geplant (kommt pünktlich, auch im Energiesparmodus) und zeigt
  /// sich auf dem Sperrbildschirm als Vollbild.
  static final _alarmDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'wecker',
      tr('Wecker'),
      channelDescription: tr('Termine als Wecker: klingeln, bis du reagierst'),
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
      vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800]),
      // FLAG_INSISTENT: Ton und Vibration wiederholen sich, bis die Benachrichtigung weg ist.
      additionalFlags: Int32List.fromList([4]),
      ongoing: true,
      autoCancel: false,
      visibility: NotificationVisibility.public,
      actions: [
        AndroidNotificationAction('snooze', tr('Schlummern (10 Min.)'), showsUserInterface: true),
        AndroidNotificationAction('done', tr('Erledigt'), showsUserInterface: true),
      ],
    ),
  );

  /// Wecker, der gerade klingelt (oder angetippt wurde): die App zeigt dann ein großes Fenster.
  final alarmRinging = ValueNotifier<AlarmInfo?>(null);
  static const _alarmChannel = MethodChannel('ideenablage/alarm');
  static const snoozeMinutes = 10;

  /// Kennung für Windows-Benachrichtigungen (fest, nie ändern: sonst erscheint die App doppelt in den
  /// Windows-Einstellungen unter „Benachrichtigungen“).
  static const windowsAppId = 'Ideenablage.Ideenablage';
  static const _windowsGuid = '6b2f3c1e-8d4a-4e7b-9f21-5a3c7d9e0b14';

  /// Plant das System die Erinnerungen (auch bei geschlossener App)?
  bool _systemPlans = false;

  /// Handy, Hintergrundprüfung (App zu): nur die Erinnerungen nach dem neuesten Stand neu planen.
  Future<void> initBackground() async {
    await _initPlugin(askPermission: false);
    _systemPlans = _ready && Platform.isAndroid;
    await reschedule();
  }

  Future<void> init() async {
    await _initPlugin(askPermission: true);
    _systemPlans = _ready && (Platform.isAndroid || Platform.isWindows);
    store.addListener(_scheduleSoon);
    await reschedule();
    if (_ready && Platform.isAndroid) {
      // App über „Schlummern“/„Erledigt“ am Wecker gestartet?
      try {
        final launch = await _plugin.getNotificationAppLaunchDetails();
        final r = launch?.notificationResponse;
        if (launch?.didNotificationLaunchApp == true && r != null) await _onResponse(r);
      } catch (_) {}
      await checkRingingAlarm();
    }
    if (!_systemPlans) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _checkDue());
      _checkDue();
    }
  }

  Future<void> _initPlugin({required bool askPermission}) async {
    try {
      tzdata.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation('Europe/Berlin'));
      } catch (_) {}
      _ready = await _plugin.initialize(
            onDidReceiveNotificationResponse: _onResponse,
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
      if (askPermission && Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint('Benachrichtigungen nicht verfügbar: $e');
      _ready = false;
    }
  }

  Timer? _debounce;
  void _scheduleSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), reschedule);
  }

  /// „Termin morgen um 10:00 Uhr · Ort“, gesehen vom Zeitpunkt der Erinnerung [at] aus.
  static String reminderText(DateTime at, DateTime start, bool allDay, String location) {
    final day = switch (daysBetween(at, start)) {
      0 => tr('heute'),
      1 => tr('morgen'),
      _ => tr('am {0}', {'0': DateFormat(tr('EE, d. MMM')).format(start)}),
    };
    final when = allDay ? day : '$day ${tr('um {0}:{1} Uhr', {'0': start.hour.toString().padLeft(2, '0'), '1': start.minute.toString().padLeft(2, '0')})}';
    final where = location.trim().isEmpty ? '' : ' · ${location.trim()}';
    return tr('Termin {when}{where}', {'when': when, 'where': where});
  }

  /// Alle anstehenden Erinnerungen (Zeitpunkt, Titel, Text, bei Weckern die Kennung des Termins).
  List<(DateTime, String, String, String?)> _upcoming() {
    final list = <(DateTime, String, String, String?)>[];
    for (final e in store.entries) {
      if (e.reminderAt != null && !e.done) {
        list.add((e.reminderAt!, e.title.isEmpty ? tr('Erinnerung') : e.title, tr('Erinnerung an deine Idee'), null));
      }
    }
    final alarms = Platform.isAndroid;
    final now = DateTime.now();
    for (final ev in store.events) {
      if (ev.reminderMinutes == null) continue;
      // Serien: die Termine der nächsten 60 Tage (und der letzten 12 Stunden zum Nachholen).
      final starts = ev.isSeries
          ? occurrences(ev.start, ev.repeat, now.subtract(const Duration(days: 1)), now.add(const Duration(days: 60)),
              skip: ev.exDates.toSet())
          : [ev.start];
      for (final s in starts) {
        // Schon Erledigtes braucht keine Erinnerung mehr.
        if (ev.isDoneOn(s)) continue;
        final at = remindAt(s, ev.allDay, ev.reminderMinutes!);
        list.add((at, ev.title, reminderText(at, s, ev.allDay, ev.location), alarms && ev.alarm ? AlarmInfo(ev.id, s, ev.title).payload : null));
      }
    }
    // Abonnierte Kalender mit eingeschalteter Erinnerung.
    for (final x in store.externalEvents) {
      final minutes = x.feed.reminderMinutes;
      if (minutes == null) continue;
      final at = remindAt(x.start, x.allDay, minutes);
      if (at.isBefore(now.subtract(const Duration(days: 1))) || at.isAfter(now.add(const Duration(days: 60)))) continue;
      if (store.isExternalDone(x.key)) continue;
      list.add((at, x.title, reminderText(at, x.start, x.allDay, x.location), null));
    }
    // Geschlummerte Wecker.
    if (alarms) {
      final byId = {for (final ev in store.events) ev.id: ev};
      for (final (at, info) in _snoozes()) {
        // Termin inzwischen abgehakt (auch auf einem anderen Gerät), gelöscht oder ohne Wecker: nicht mehr klingeln.
        final ev = byId[info.eventId];
        if (ev == null || !ev.alarm || ev.isDoneOn(info.start)) continue;
        if (at.isAfter(now.subtract(const Duration(hours: 1)))) {
          list.add((at, info.title, tr('Geschlummert'), info.payload));
        }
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
      final signature = list.map((r) => '${r.$1.millisecondsSinceEpoch}|${r.$2}|${r.$3}|${r.$4}').join('\n');
      if (signature == _planned) return;
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      // Pünktlich auf die Minute, auch im Energiesparmodus (Kalender-Apps dürfen das).
      _exact ??= await android?.canScheduleExactNotifications() ?? false;
      // Nur Geplantes löschen: Was gerade angezeigt wird (z. B. ein klingelnder Wecker), bleibt.
      if (Platform.isAndroid) {
        await _plugin.cancelAllPendingNotifications();
      } else {
        await _plugin.cancelAll();
      }
      var id = 1;
      for (final r in list) {
        final alarm = r.$4 != null;
        await _plugin.zonedSchedule(
          id: id++,
          title: r.$2,
          body: r.$3,
          payload: r.$4,
          scheduledDate: tz.TZDateTime.from(r.$1, tz.local),
          notificationDetails: alarm ? _alarmDetails : _details,
          androidScheduleMode: alarm && _exact!
              ? AndroidScheduleMode.alarmClock
              : (_exact! ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle),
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
    // Mini-Kalender: erinnert nur, solange die große App zu ist (sonst käme alles doppelt).
    if (store.widgetMode && await ProcessLocks.mainAppRunning()) {
      _lastCheck = now;
      return;
    }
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
    int? mini;
    try {
      mini = int.tryParse((await _miniCheckFile.readAsString()).trim());
    } catch (_) {}
    if (store.widgetMode) return mini;
    // Große App: Was der Mini-Kalender inzwischen schon gezeigt hat, nicht noch einmal zeigen.
    final own = store.prefs.getInt('lastReminderCheck');
    if (own == null || mini == null) return own ?? mini;
    return own > mini ? own : mini;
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

  // ---- Wecker ----

  /// Vor dem ersten Wecker: Android 14+ fragt, ob die App im Vollbild (Sperrbildschirm) klingeln darf.
  Future<void> prepareAlarms() async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestFullScreenIntentPermission();
      if (!(await android?.canScheduleExactNotifications() ?? true)) await android?.requestExactAlarmsPermission();
      _exact = null;
    } catch (e) {
      debugPrint('Wecker-Berechtigung: $e');
    }
  }

  Future<void> _onResponse(NotificationResponse r) async {
    final info = AlarmInfo.parse(r.payload);
    if (info == null) return;
    switch (r.actionId) {
      case 'snooze':
        await snooze(info, notificationId: r.id);
      case 'done':
        await finishAlarm(info, done: true, notificationId: r.id);
      default:
        if (await _stopIfDone(info, r.id)) return;
        alarmRinging.value = info.withId(r.id);
    }
  }

  /// App kommt nach vorne: klingelt gerade ein Wecker? Dann das große Fenster zeigen.
  Future<void> checkRingingAlarm() async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      for (final n in await _plugin.getActiveNotifications()) {
        final info = AlarmInfo.parse(n.payload);
        if (info != null) {
          if (await _stopIfDone(info, n.id)) continue;
          alarmRinging.value = info.withId(n.id);
          return;
        }
      }
    } catch (_) {}
  }

  /// Termin inzwischen abgehakt (z. B. auf einem anderen Gerät) oder gelöscht: Wecker still beenden.
  Future<bool> _stopIfDone(AlarmInfo info, int? notificationId) async {
    // Ohne geladene Termine (z. B. Datenordner fehlt) nichts entscheiden.
    if (store.events.isEmpty) return false;
    final ev = store.events.where((e) => e.id == info.eventId).firstOrNull;
    if (ev != null && !ev.isDoneOn(info.start)) return false;
    await _stopRinging(notificationId);
    _removeSnooze(info);
    return true;
  }

  /// Wecker aus: Benachrichtigung weg, auf Wunsch den Termin (an dem Tag) abhaken.
  Future<void> finishAlarm(AlarmInfo info, {bool done = false, int? notificationId}) async {
    alarmRinging.value = null;
    await _stopRinging(notificationId);
    _removeSnooze(info);
    if (done) {
      final ev = store.events.where((e) => e.id == info.eventId).firstOrNull;
      if (ev != null) await store.setEventDone(ev, true, on: info.day);
    }
    await setShowOnLockScreen(false);
  }

  /// In [snoozeMinutes] Minuten noch einmal klingeln.
  Future<void> snooze(AlarmInfo info, {int? notificationId}) async {
    alarmRinging.value = null;
    await _stopRinging(notificationId);
    final list = _snoozes().where((x) => x.$2.key != info.key).toList()
      ..add((DateTime.now().add(const Duration(minutes: snoozeMinutes)), info));
    await store.prefs.setString('alarmSnoozes', jsonEncode([
      for (final (at, i) in list) {'at': at.millisecondsSinceEpoch, 'p': i.payload},
    ]));
    _planned = null;
    await reschedule();
    await setShowOnLockScreen(false);
  }

  Future<void> _stopRinging(int? id) async {
    try {
      if (id != null) {
        await _plugin.cancel(id: id);
      } else {
        for (final n in await _plugin.getActiveNotifications()) {
          if (AlarmInfo.parse(n.payload) != null && n.id != null) await _plugin.cancel(id: n.id!);
        }
      }
    } catch (_) {}
  }

  List<(DateTime, AlarmInfo)> _snoozes() {
    try {
      final raw = jsonDecode(store.prefs.getString('alarmSnoozes') ?? '[]') as List;
      return [
        for (final x in raw)
          if (x is Map && x['at'] is int && AlarmInfo.parse(x['p'] as String?) != null)
            (DateTime.fromMillisecondsSinceEpoch(x['at'] as int), AlarmInfo.parse(x['p'] as String?)!),
      ];
    } catch (_) {
      return [];
    }
  }

  void _removeSnooze(AlarmInfo info) {
    final list = _snoozes().where((x) => x.$2.key != info.key).toList();
    store.prefs.setString('alarmSnoozes', jsonEncode([
      for (final (at, i) in list) {'at': at.millisecondsSinceEpoch, 'p': i.payload},
    ]));
  }

  /// Darf die App über dem Sperrbildschirm erscheinen (nur solange ein Wecker klingelt)?
  static Future<void> setShowOnLockScreen(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('showOnLockScreen', on);
    } catch (_) {}
  }

  void dispose() {
    _timer?.cancel();
    store.removeListener(_scheduleSoon);
  }
}

/// Ein Wecker: welcher Termin an welchem Tag (steht als Text in der Benachrichtigung).
class AlarmInfo {
  AlarmInfo(this.eventId, this.start, this.title, {this.notificationId});
  final String eventId;
  final DateTime start;
  final String title;
  final int? notificationId;

  DateTime get day => DateTime(start.year, start.month, start.day);
  String get key => '$eventId|${start.millisecondsSinceEpoch}';
  String get payload => jsonEncode({'alarm': eventId, 'start': start.millisecondsSinceEpoch, 'title': title});

  AlarmInfo withId(int? id) => AlarmInfo(eventId, start, title, notificationId: id);

  static AlarmInfo? parse(String? payload) {
    if (payload == null || !payload.startsWith('{')) return null;
    try {
      final j = jsonDecode(payload) as Map<String, dynamic>;
      if (j['alarm'] is! String || j['start'] is! int) return null;
      return AlarmInfo(j['alarm'] as String, DateTime.fromMillisecondsSinceEpoch(j['start'] as int), j['title'] as String? ?? '');
    } catch (_) {
      return null;
    }
  }
}
