import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../backup.dart';
import '../board_transfer.dart';
import '../export.dart';
import '../main.dart';
import '../models.dart';
import '../storyboard_model.dart';
import 'theme.dart';
import '../errors.dart';
import '../i18n.dart';

final _stamp = DateFormat('yyyy-MM-dd');
final _when = DateFormat(tr('d.M.yyyy, HH:mm'));

String _content(BackupInfo b) => '${countLabel(b.ideas, tr('1 Idee'), tr('{n} Ideen'))}, '
    '${countLabel(b.files, tr('1 Datei'), tr('{n} Dateien'))}';

/// Zeigt einen Wartedialog, solange [work] läuft. Fehler kommen als Meldung unten.
Future<T?> _withProgress<T>(BuildContext context, String label, Future<T> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 20),
          Expanded(child: Text(label)),
        ]),
      ),
    ),
  );
  try {
    return await work();
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Hat nicht geklappt: {e}', {'e': friendlyError(e)}))));
    return null;
  } finally {
    nav.pop();
  }
}

/// Lässt den Nutzer einen Speicherort wählen und kopiert [source] dorthin. false = abgebrochen.
Future<bool> _saveForUser(String fileName, File source, {String mime = 'application/zip'}) async {
  if (FilePicker.supportsSaveFileFromStream) {
    final uri = await FilePicker.saveFileFromStream(
      fileName: fileName,
      mimeType: mime,
      data: source.openRead().map((c) => c is Uint8List ? c : Uint8List.fromList(c)),
    );
    return uri != null;
  }
  final uri = await FilePicker.saveFile(fileName: fileName, bytes: await source.readAsBytes(), mimeType: mime);
  return uri != null;
}

Future<File> _tempFile(String name) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'export'));
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  return File(p.join(dir.path, name));
}

void _done(BuildContext context, String text) {
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

/// Ganzes Backup als ZIP an einen Ort nach Wahl.
Future<void> createBackupFlow(BuildContext context) async {
  final store = AppScope.of(context);
  final name = tr('Ideenablage-Backup-{0}.zip', {'0': _stamp.format(DateTime.now())});
  final tmp = await _tempFile(name);
  if (!context.mounted) return;
  final info = await _withProgress(context, tr('Backup wird erstellt …'), () => store.backupTo(tmp.path));
  if (info == null) return;
  final saved = await _saveForUser(name, tmp);
  if (saved && context.mounted) _done(context, tr('Backup gespeichert: {0}.', {'0': _content(info)}));
}

/// Backup zurückspielen: aus einer gewählten Datei oder aus [path] (automatisches Backup).
Future<void> restoreFlow(BuildContext context, {String? path}) async {
  final store = AppScope.of(context);
  var zip = path;
  if (zip == null) {
    final picked = await FilePicker.pickFiles(
      dialogTitle: tr('Backup wählen'),
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    zip = picked.isEmpty ? null : picked.first.path;
    if (zip == null) return;
  }
  final BackupInfo info;
  try {
    info = await readBackupInfo(zip);
  } catch (e) {
    if (context.mounted) _done(context, '$e');
    return;
  }
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Backup zurückspielen?')),
      content: SizedBox(
        width: 420,
        child: Text(
          tr('Backup vom {0} (Version {1}) mit {2}.\n\nDieses Gerät und die Dropbox bekommen den Stand des Backups. Der jetzige Stand wird vorher gesichert.', {'0': _when.format(info.createdAt), '1': info.appVersion, '2': _content(info)}),
          style: const TextStyle(height: 1.45),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Zurückspielen'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final res = await _withProgress(context, tr('Backup wird zurückgespielt …'), () => store.restoreFrom(zip!));
  if (res != null && context.mounted) _done(context, tr('Backup vom {0} ist zurückgespielt.', {'0': _when.format(res.createdAt)}));
}

/// Ideen als Markdown samt Anhängen in einer ZIP-Datei.
Future<void> exportEntriesFlow(BuildContext context, List<Entry> entries, String name, {bool byCategory = false}) async {
  final store = AppScope.of(context);
  if (entries.isEmpty) {
    _done(context, tr('Hier gibt es keine Ideen zum Exportieren.'));
    return;
  }
  final fileName = '${safeFileName(name)}.zip';
  final tmp = await _tempFile(fileName);
  if (!context.mounted) return;
  final items = store.exportItems(entries, byCategory: byCategory);
  final ok = await _withProgress(context, tr('Export wird erstellt …'), () async {
    await writeMarkdownZip(tmp.path, items);
    return true;
  });
  if (ok != true) return;
  final saved = await _saveForUser(fileName, tmp);
  if (saved && context.mounted) {
    _done(context, entries.length == 1 ? tr('Idee exportiert.') : tr('{0} Ideen exportiert.', {'0': entries.length}));
  }
}

/// Eigene Termine als .ics-Datei.
Future<void> exportCalendarFlow(BuildContext context) async {
  final store = AppScope.of(context);
  final events = store.events;
  if (events.isEmpty) {
    _done(context, tr('Es gibt noch keine eigenen Termine.'));
    return;
  }
  final name = tr('Ideenablage-Termine-{0}.ics', {'0': _stamp.format(DateTime.now())});
  final tmp = await _tempFile(name);
  await tmp.writeAsString(eventsToIcs(events));
  final saved = await _saveForUser(name, tmp, mime: 'text/calendar');
  if (saved && context.mounted) _done(context, countLabel(events.length, tr('1 Termin exportiert.'), tr('{n} Termine exportiert.')));
}

/// Bereich „Backup und Export“ in den Einstellungen.
class BackupSection extends StatefulWidget {
  const BackupSection({super.key});

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<BackupSection> {
  Future<List<BackupInfo>>? _auto;
  bool _showAuto = false;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final pal = Palette.of(context);
    final muted = TextStyle(fontSize: 13, color: pal.muted, height: 1.45);
    _auto ??= store.autoBackups.list();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('Eine ZIP-Datei mit allem. Am besten außerhalb der Dropbox aufbewahren.'),
          style: muted,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: store.restoring ? null : () => createBackupFlow(context),
              icon: const Icon(Icons.archive_outlined, size: 18),
              label: Text(tr('Backup erstellen')),
            ),
            OutlinedButton.icon(
              onPressed: store.restoring
                  ? null
                  : () async {
                      await restoreFlow(context);
                      setState(() => _auto = null);
                    },
              icon: const Icon(Icons.unarchive_outlined, size: 18),
              label: Text(tr('Backup zurückspielen')),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(tr('Exportieren'), style: TextStyle(fontWeight: FontWeight.w600, color: pal.ink)),
        const SizedBox(height: 4),
        Text(tr('Ideen als Markdown mit Anhängen, Termine als .ics-Datei.'), style: muted),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => exportEntriesFlow(context, store.entries, tr('Ideenablage-Export-{0}', {'0': _stamp.format(DateTime.now())}),
                  byCategory: true),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: Text(tr('Alle Ideen exportieren')),
            ),
            OutlinedButton.icon(
              onPressed: () => exportCalendarFlow(context),
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(tr('Termine exportieren')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<BackupInfo>>(
          future: _auto,
          builder: (context, snap) {
            final list = snap.data ?? const <BackupInfo>[];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => setState(() => _showAuto = !_showAuto),
                  title: Text(tr('Automatische Backups ({0})', {'0': list.length}), style: TextStyle(fontWeight: FontWeight.w600, color: pal.ink)),
                  subtitle: Text(tr('Vor jedem Update und Zurückspielen. Die letzten 3 bleiben.'),
                      style: muted),
                  trailing: Icon(_showAuto ? Icons.expand_less : Icons.expand_more),
                ),
                if (_showAuto)
                  for (final b in list)
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 8),
                      leading: const Icon(Icons.history, size: 20),
                      title: Text(_when.format(b.createdAt)),
                      subtitle: Text('${b.reason ?? 'Automatisch'} · ${_content(b)}'),
                      trailing: TextButton(
                        onPressed: store.restoring
                            ? null
                            : () async {
                                await restoreFlow(context, path: b.path);
                                setState(() => _auto = null);
                              },
                        child: Text(tr('Zurückspielen')),
                      ),
                    ),
                if (_showAuto && list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 4),
                    child: Text(tr('Noch keine automatischen Backups.'), style: muted),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Ein Storyboard als Datei speichern (zum Einlesen auf einem anderen Gerät).
Future<void> exportBoardFlow(BuildContext context, Board b) async {
  final store = AppScope.of(context);
  final safe = b.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  final name = '${safe.isEmpty ? 'Storyboard' : safe}.$boardFileExtension';
  await store.commitEdits();
  final tmp = await _tempFile(name);
  if (!context.mounted) return;
  final n = await _withProgress(context, tr('Storyboard wird exportiert …'), () => store.exportBoardTo(b, tmp.path));
  if (n == null) return;
  final saved = await _saveForUser(name, tmp, mime: 'application/octet-stream');
  if (saved && context.mounted) {
    _done(context, tr('„{0}“ exportiert mit {1}.', {'0': b.name, '1': countLabel(n, tr('1 Idee'), tr('{n} Ideen'))}));
  }
}

/// Eine Storyboard-Datei einlesen. Gibt die ID des neuen Boards zurück.
Future<String?> importBoardFlow(BuildContext context) async {
  final store = AppScope.of(context);
  // Android kennt die Endung nicht: dort jede Datei anbieten.
  final picked = await FilePicker.pickFiles(
    dialogTitle: tr('Storyboard-Datei wählen'),
    type: Platform.isAndroid ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isAndroid ? null : [boardFileExtension],
  );
  final path = picked.isEmpty ? null : picked.first.path;
  if (path == null || !context.mounted) return null;
  final b = await _withProgress(context, tr('Storyboard wird eingelesen …'), () => store.importBoardFrom(path));
  if (b != null && context.mounted) _done(context, tr('„{0}“ eingelesen.', {'0': b.name}));
  return b?.id;
}
