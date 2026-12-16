import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../notifications.dart';
import 'theme.dart';

/// Zeigt einen klingelnden Wecker bildschirmfüllend (auch über dem Sperrbildschirm), bis man reagiert.
class AlarmListener extends StatefulWidget {
  const AlarmListener({super.key, required this.reminders, required this.child});
  final Reminders reminders;
  final Widget child;

  @override
  State<AlarmListener> createState() => _AlarmListenerState();
}

class _AlarmListenerState extends State<AlarmListener> {
  String? _showing;

  @override
  void initState() {
    super.initState();
    widget.reminders.alarmRinging.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    widget.reminders.alarmRinging.removeListener(_changed);
    super.dispose();
  }

  Future<void> _changed() async {
    final info = widget.reminders.alarmRinging.value;
    final ctx = navigatorKey.currentContext;
    if (info == null || ctx == null || _showing == info.key) return;
    _showing = info.key;
    await Reminders.setShowOnLockScreen(true);
    if (!ctx.mounted) return;
    await Navigator.of(ctx, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: true,
        pageBuilder: (_, _, _) => _AlarmPage(info: info, reminders: widget.reminders),
      ),
    );
    _showing = null;
    await Reminders.setShowOnLockScreen(false);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AlarmPage extends StatelessWidget {
  const _AlarmPage({required this.info, required this.reminders});
  final AlarmInfo info;
  final Reminders reminders;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final time = DateFormat.Hm(I18n.locale).format(info.start);
    final day = DateFormat.MMMMEEEEd(I18n.locale).format(info.start);
    Future<void> close(Future<void> Function() action) async {
      final nav = Navigator.of(context);
      await action();
      if (nav.canPop()) nav.pop();
    }

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: p.ground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(),
                Icon(Icons.alarm, size: 72, color: p.accent),
                const SizedBox(height: 20),
                Text(time,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 64, fontWeight: FontWeight.w700, color: p.ink)),
                Text(day, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: p.muted)),
                const SizedBox(height: 24),
                Text(info.title.isEmpty ? tr('Wecker') : info.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: p.ink)),
                const Spacer(),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64)),
                  onPressed: () => close(() => reminders.finishAlarm(info, done: true, notificationId: info.notificationId)),
                  icon: const Icon(Icons.check),
                  label: Text(tr('Erledigt'), style: const TextStyle(fontSize: 18)),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => close(() => reminders.snooze(info, notificationId: info.notificationId)),
                  icon: const Icon(Icons.snooze),
                  label: Text(tr('Schlummern (10 Min.)'), style: const TextStyle(fontSize: 16)),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => close(() => reminders.finishAlarm(info, notificationId: info.notificationId)),
                  child: Text(tr('Nur ausschalten')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
