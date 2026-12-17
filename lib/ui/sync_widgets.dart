import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import 'settings_page.dart' show formatPercent;
import 'theme.dart';
import '../i18n.dart';

String syncStatusText(BuildContext context) {
  final sync = AppScope.of(context).sync;
  if (!sync.connected) return tr('Dropbox nicht verbunden');
  if (sync.syncing) return tr('Wird abgeglichen…');
  if (sync.needsPassword) return tr('Passwort nötig');
  if (sync.lastError != null) return tr('Fehler beim Abgleich');
  final last = sync.lastSync;
  if (last == null) return tr('Noch nie abgeglichen');
  final now = DateTime.now();
  final mins = now.difference(last).inMinutes;
  if (mins < 1) return tr('Gerade abgeglichen');
  if (mins < 60) return tr('Vor {mins} Min. abgeglichen', {'mins': mins});
  if (last.day == now.day && now.difference(last).inHours < 24) return tr('Heute {0} abgeglichen', {'0': DateFormat('HH:mm').format(last)});
  return tr('Zuletzt {0}', {'0': DateFormat(tr('d. MMM, HH:mm')).format(last)});
}

Future<void> runSync(BuildContext context, VoidCallback openSettings) async {
  final sync = AppScope.of(context).sync;
  if (!sync.connected) {
    openSettings();
    return;
  }
  await sync.sync(reloadAlways: true);
  if (!context.mounted) return;
  if (sync.needsPassword) openSettings();
  final msg = sync.lastError ?? sync.lastResult ?? tr('Fertig');
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
}

/// Sync-Kasten unten in der Seitenleiste (PC).
class SyncCard extends StatelessWidget {
  const SyncCard({super.key, required this.openSettings});
  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final sync = AppScope.of(context).sync;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.ground, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(sync.lastError != null ? Icons.cloud_off_outlined : Icons.cloud_outlined, size: 16, color: p.muted),
              const SizedBox(width: 8),
              Expanded(child: Text(syncStatusText(context), style: TextStyle(fontSize: 13, color: p.muted))),
            ],
          ),
          if (sync.connected && sync.space?.freePercent != null) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Text(tr('{0} Speicher frei', {'0': formatPercent(sync.space!.freePercent!)}),
                  style: TextStyle(fontSize: 12, color: p.muted)),
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.ink, foregroundColor: p.ground),
            onPressed: sync.syncing ? null : () => runSync(context, openSettings),
            icon: sync.syncing
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.muted))
                : const Icon(Icons.sync, size: 18),
            label: Text(sync.connected ? tr('Synchronisieren') : tr('Verbinden')),
          ),
        ],
      ),
    );
  }
}

/// Sync-Knopf für die Handy-Ansicht.
class SyncIconButton extends StatelessWidget {
  const SyncIconButton({super.key, required this.openSettings});
  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    return IconButton(
      tooltip: syncStatusText(context),
      onPressed: sync.syncing ? null : () => runSync(context, openSettings),
      icon: sync.syncing
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(sync.lastError != null ? Icons.sync_problem : Icons.sync),
    );
  }
}
