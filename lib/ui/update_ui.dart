import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import '../errors.dart';
import '../i18n.dart';
import '../main.dart';
import '../updater.dart';
import 'theme.dart';

/// Einstellung „Beim Start nach Updates suchen“ und wann zuletzt gesucht wurde.
const _autoKey = 'updateAutoCheck';
const _lastKey = 'updateLastCheck';

/// Höchstens so oft beim Start bei GitHub nachfragen.
const _checkEvery = Duration(hours: 12);

/// Beim App-Start (nach ein paar Sekunden): neue Version da? Dann nachfragen.
Future<void> startupUpdateCheck() async {
  if (Updater.kind == UpdateKind.none) return;
  await Future<void>.delayed(const Duration(seconds: 5));
  final ctx = navigatorKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  final prefs = AppScope.of(ctx).prefs;
  if (!(prefs.getBool(_autoKey) ?? true)) return;
  final last = DateTime.tryParse(prefs.getString(_lastKey) ?? '');
  if (last != null && DateTime.now().difference(last) < _checkEvery) return;
  final info = await Updater.check();
  await prefs.setString(_lastKey, DateTime.now().toIso8601String());
  final ctx2 = navigatorKey.currentContext;
  if (info == null || ctx2 == null || !ctx2.mounted) return;
  await showUpdateDialog(ctx2, info);
}

/// Fragt, ob [info] installiert werden soll, und zeigt den Fortschritt.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) async {
  final store = AppScope.of(context);
  final reminders = AppScope.remindersOf(context);
  final kind = Updater.kind;
  double? progress;
  var busy = false;
  String? error;

  Future<void> run(StateSetter setState) async {
    if (info.downloadUrl == null) {
      await launchUrl(Uri.parse(info.downloadUrl ?? info.pageUrl), mode: LaunchMode.externalApplication);
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      return;
    }
    setState(() {
      busy = true;
      error = null;
      progress = null;
    });
    try {
      // Erst alles sichern: die App beendet sich nach dem Update.
      await store.commitEdits();
      await reminders.reschedule();
      await store.sync.finishPending().timeout(const Duration(seconds: 90), onTimeout: () {});
      void onProgress(double v) => setState(() => progress = v);
      if (kind == UpdateKind.android) {
        // Ohne Erlaubnis „Unbekannte Apps installieren“ erst dorthin schicken.
        if (!await AndroidUpdate.canInstall()) {
          await AndroidUpdate.allowInstall();
          setState(() {
            busy = false;
            error = tr('Bitte „Unbekannte Apps installieren“ für Ideenablage erlauben und dann erneut auf „Aktualisieren“ tippen.');
          });
          return;
        }
        await AndroidUpdate.install(info, onProgress: onProgress);
      } else if (kind == UpdateKind.appImage) {
        await Updater.installAppImage(info, onProgress: onProgress);
      } else {
        await Updater.installWindows(info, onProgress: onProgress);
      }
    } catch (e) {
      setState(() {
        busy = false;
        error = friendlyError(e);
      });
    }
  }

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) {
        final p = Palette.of(c);
        return AlertDialog(
          title: Text(tr('Version {v} ist da', {'v': info.version})),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kind == UpdateKind.android
                      ? busy
                          ? tr('Wird geladen. Danach „Installieren“ tippen.')
                          : tr('Die App lädt das Update und öffnet die Installation. Deine Daten bleiben.')
                      : busy
                          ? tr('Wird geladen. Die App startet danach neu.')
                          : tr('Die App lädt das Update und startet neu. Deine Daten bleiben.'),
                  style: TextStyle(color: p.ink, height: 1.4),
                ),
                if (busy) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: progress),
                ],
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(tr('Update fehlgeschlagen: {e}', {'e': error}),
                      style: TextStyle(color: Theme.of(c).colorScheme.error, fontSize: 13)),
                ],
                const SizedBox(height: 8),
                TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => launchUrl(Uri.parse(info.pageUrl), mode: LaunchMode.externalApplication),
                  child: Text(error != null ? tr('Selbst herunterladen') : tr('Was ist neu?')),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(c), child: Text(tr('Später'))),
            FilledButton(
              onPressed: busy ? null : () => run(setState),
              child: Text(tr('Aktualisieren')),
            ),
          ],
        );
      },
    ),
  );
}

/// Einstellungen → Updates: Version, automatisch suchen, jetzt suchen.
class UpdateSettings extends StatefulWidget {
  const UpdateSettings({super.key});

  @override
  State<UpdateSettings> createState() => _UpdateSettingsState();
}

class _UpdateSettingsState extends State<UpdateSettings> {
  bool checking = false;
  String? status;

  Future<void> _checkNow() async {
    setState(() {
      checking = true;
      status = null;
    });
    try {
      final info = await Updater.check(quiet: false);
      if (!mounted) return;
      await AppScope.of(context).prefs.setString(_lastKey, DateTime.now().toIso8601String());
      setState(() => status = info == null ? tr('Du hast die neueste Version.') : null);
      if (info != null && mounted) await showUpdateDialog(context, info);
    } catch (e) {
      if (mounted) {
        // Grund kurz mit anzeigen, damit Fehler gemeldet werden können.
        final why = friendlyError(e).split('\n').first;
        setState(() => status = '${tr('Keine Verbindung zu GitHub.')}\n${why.length > 120 ? '${why.substring(0, 120)}…' : why}');
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final prefs = AppScope.of(context).prefs;
    final kind = Updater.kind;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Installiert: Version {v}', {'v': appVersion}), style: TextStyle(fontSize: 13, color: p.muted)),
        if (kind == UpdateKind.none)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('Updates kommen über die Paketverwaltung (z. B. pacman).'),
                style: TextStyle(fontSize: 13, color: p.muted)),
          )
        else ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Beim Start nach Updates suchen')),
            value: prefs.getBool(_autoKey) ?? true,
            onChanged: (v) async {
              await prefs.setBool(_autoKey, v);
              setState(() {});
            },
          ),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: checking ? null : _checkNow,
                icon: checking
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.system_update_alt, size: 18),
                label: Text(tr('Jetzt suchen')),
              ),
              const SizedBox(width: 12),
              if (status != null) Flexible(child: Text(status!, style: TextStyle(fontSize: 13, color: p.muted))),
            ],
          ),
        ],
      ],
    );
  }
}
