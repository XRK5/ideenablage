import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_check.dart';
import 'calendar_file.dart';
import 'desktop.dart';
import 'intake.dart';
import 'linux_desktop.dart';
import 'mini_paths.dart';
import 'notifications.dart';
import 'store.dart';
import 'sync/process_locks.dart';
import 'today_widget.dart';
import 'updater.dart';
import 'ui/alarm_view.dart';
import 'ui/mini_calendar.dart';
import 'ui/missing_folder_page.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/update_ui.dart';
import 'i18n.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final widget = args.contains('--widget');
  if (widget) useMainAppPaths();
  if (!widget && Desktop.hasMiniCalendar) {
    // Dem Mini-Kalender zeigen, dass die große App läuft (dann gleicht nur sie ab), und einen
    // gerade laufenden Abgleich des Mini-Kalenders abwarten, bevor Einstellungen und Daten gelesen werden.
    await ProcessLocks.holdMainApp();
    await ProcessLocks.waitForWidgetSync();
  }
  await I18n.load((await SharedPreferences.getInstance()).getString('language'));
  Intl.defaultLocale = I18n.locale;
  await initializeDateFormatting(I18n.locale);
  if (widget) {
    // Kleiner Kalender für den Linux-Desktop (eigenes Fenster, siehe ui/mini_calendar.dart).
    final store = AppStore();
    await store.init(widgetMode: true);
    // Linux: Erinnerungen zeigt der Mini-Kalender, solange die große App zu ist (Windows plant sie im System).
    final reminders = Reminders(store);
    if (Platform.isLinux) await reminders.init();
    CalendarFile(store).start();
    runApp(MiniCalendarApp(store: store, reminders: reminders));
    return;
  }
  // Handy: läuft gerade die Hintergrundprüfung, kurz abwarten (nicht beide gleichzeitig im Datenordner).
  await BackgroundCheck.waitIfRunning(await SharedPreferences.getInstance());
  final store = AppStore();
  await store.init();
  var loadedAt = DateTime.now().millisecondsSinceEpoch;
  await BackgroundCheck.markActive(store.prefs);
  final reminders = Reminders(store);
  await reminders.init();
  // Handy: alle 15 Minuten auch bei geschlossener App neue Stände holen und Erinnerungen neu planen.
  unawaited(BackgroundCheck.register());
  if (BackgroundCheck.supported) {
    // Solange die App offen ist, bleibt die Hintergrundprüfung still.
    Timer.periodic(const Duration(minutes: 4), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) BackgroundCheck.markActive(store.prefs);
    });
  }
  final calendarFile = CalendarFile(store)..start();
  runApp(App(store: store, reminders: reminders));
  _lifecycle = AppLifecycleListener(
    // App verschwindet (Handy: in den Hintergrund): offenes Storyboard speichern, Vorgemerktes noch abgleichen.
    onHide: () async {
      unawaited(BackgroundCheck.markActive(store.prefs));
      await store.commitEdits();
      // Gerade geänderte Erinnerungen sofort planen (nicht erst nach 2 s, dann ist die App evtl. schon zu).
      await reminders.reschedule();
      store.sync.appPaused();
    },
    // Zurück in der App: abonnierte Kalender auffrischen, wenn sie älter als 30 Minuten sind.
    onShow: () async {
      if (BackgroundCheck.supported) {
        await BackgroundCheck.markActive(store.prefs);
        // Hat die Hintergrundprüfung inzwischen etwas geholt? Dann neu einlesen.
        await BackgroundCheck.waitIfRunning(store.prefs);
        if (BackgroundCheck.changedSince(store.prefs, loadedAt)) {
          loadedAt = DateTime.now().millisecondsSinceEpoch;
          await store.reload();
        }
      }
      store.refreshFeeds(ifOlderThan: AppStore.feedMaxAge);
      // Zurück in der App: Änderungen anderer Geräte holen, damit hier nicht am alten Stand weitergearbeitet wird.
      store.sync.pullIfStale();
      // Wecker klingelt gerade? Dann das Weckerfenster zeigen.
      reminders.checkRingingAlarm();
    },
    // PC: Klick ins Fenster, das die ganze Zeit offen war. Dann kurz nach Neuem fragen (kein Timer; war
    // der letzte Abgleich gerade erst, passiert nichts).
    onResume: () {
      if (!Desktop.isLinux && !Desktop.isWindows) return;
      store.refreshFeeds(ifOlderThan: AppStore.feedMaxAge);
      store.sync.pullIfStale();
    },
    // Fenster wird geschlossen: ungespeichertes Storyboard nicht verlieren.
    onExitRequested: () async {
      await store.discardHeldBoards();
      await store.commitEdits();
      await reminders.reschedule();
      await calendarFile.write();
      return AppExitResponse.exit;
    },
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => Intake(store, navigatorKey).start());
  TodayWidgetFeed(store).start();
  // AppImage: Startmenü-Eintrag; AppImage, Windows und Android: nach neuer Version fragen.
  unawaited(LinuxDesktop.integrateAppImage());
  unawaited(startupUpdateCheck());
  unawaited(Updater.cleanupDownloads());
}

final navigatorKey = GlobalKey<NavigatorState>();

Locale get appLocale => I18n.lang == 'de' ? const Locale('de', 'DE') : const Locale('en', 'US');
const supportedAppLocales = [Locale('de', 'DE'), Locale('en', 'US')];
// ignore: unused_element
late final AppLifecycleListener _lifecycle;

/// Macht Datenhaltung und Erinnerungen überall im Widget-Baum verfügbar.
class AppScope extends InheritedNotifier<AppStore> {
  const AppScope({super.key, required AppStore store, required this.reminders, required super.child})
      : super(notifier: store);
  final Reminders reminders;

  static AppStore of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static Reminders remindersOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.reminders;
}

class App extends StatelessWidget {
  const App({super.key, required this.store, required this.reminders});
  final AppStore store;
  final Reminders reminders;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: store,
      reminders: reminders,
      // Nur das Farbschema baut die ganze App neu auf, nicht jede kleine Änderung.
      child: ValueListenableBuilder(
        valueListenable: store.themeModeNotifier,
        builder: (context, _, _) => MaterialApp(
          title: tr('Ideenablage'),
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Palette.light),
          darkTheme: buildTheme(Palette.darkPalette),
          themeMode: switch (store.themeMode) {
            ThemeModeSetting.system => ThemeMode.system,
            ThemeModeSetting.light => ThemeMode.light,
            ThemeModeSetting.dark => ThemeMode.dark,
          },
          locale: appLocale,
          supportedLocales: supportedAppLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          navigatorKey: navigatorKey,
          // Fehlt der Datenordner, erst fragen (suchen oder neu anlegen), dann die App zeigen.
          home: ValueListenableBuilder(
            valueListenable: store.dataFolderMissing,
            builder: (context, missing, _) =>
                missing ? const MissingFolderPage() : AlarmListener(reminders: reminders, child: const Shell()),
          ),
        ),
      ),
    );
  }
}
