import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'intake.dart';
import 'notifications.dart';
import 'store.dart';
import 'ui/mini_calendar.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Intl.defaultLocale = 'de_DE';
  await initializeDateFormatting('de_DE');
  if (args.contains('--widget')) {
    // Kleiner Kalender für den Linux-Desktop (eigenes Fenster, siehe ui/mini_calendar.dart).
    final store = AppStore();
    await store.init(widgetMode: true);
    runApp(MiniCalendarApp(store: store));
    return;
  }
  final store = AppStore();
  await store.init();
  final reminders = Reminders(store);
  await reminders.init();
  runApp(App(store: store, reminders: reminders));
  // App verschwindet (Handy: in den Hintergrund): Vorgemerktes noch abgleichen.
  _lifecycle = AppLifecycleListener(onHide: store.sync.appPaused);
  WidgetsBinding.instance.addPostFrameCallback((_) => Intake(store, navigatorKey).start());
}

final navigatorKey = GlobalKey<NavigatorState>();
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
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => MaterialApp(
          title: 'Ideenablage',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Palette.light),
          darkTheme: buildTheme(Palette.darkPalette),
          themeMode: switch (store.themeMode) {
            ThemeModeSetting.system => ThemeMode.system,
            ThemeModeSetting.light => ThemeMode.light,
            ThemeModeSetting.dark => ThemeMode.dark,
          },
          locale: const Locale('de', 'DE'),
          supportedLocales: const [Locale('de', 'DE')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          navigatorKey: navigatorKey,
          home: const Shell(),
        ),
      ),
    );
  }
}
