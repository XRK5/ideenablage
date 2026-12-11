import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../backup.dart';
import '../export.dart';
import '../main.dart';
import '../models.dart';
import 'theme.dart';

final _stamp = DateFormat('yyyy-MM-dd');
final _when = DateFormat('d.M.yyyy, HH:mm', 'de');

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
String _content(BackupInfo b) => '${_count(b.ideas, 'Idee', 'Ideen')}, ${_count(b.files, 'Datei', 'Dateien')}';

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
    messenger.showSnackBar(SnackBar(content: Text('Hat nicht geklappt: $e')));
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
  final name = 'Ideenablage-Backup-${_stamp.format(DateTime.now())}.zip';
  final tmp = await _tempFile(name);
  if (!context.mounted) return;
  final info = await _withProgress(context, 'Backup wird erstellt …', () => store.backupTo(tmp.path));
  if (info == null) return;
  final saved = await _saveForUser(name, tmp);
  if (saved && context.mounted) _done(context, 'Backup gespeichert: ${_content(info)}.');
}

/// Backup zurückspielen: aus einer gewählten Datei oder aus [path] (automatisches Backup).
Future<void> restoreFlow(BuildContext context, {String? path}) async {
  final store = AppScope.of(context);
  var zip = path;
  if (zip == null) {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Backup wählen',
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
      title: const Text('Backup zurückspielen?'),
      content: SizedBox(
        width: 420,
        child: Text(
          'Backup vom ${_when.format(info.createdAt)} (Version ${info.appVersion}) mit ${_content(info)}.\n\n'
          'Alle Daten auf diesem Gerät werden durch das Backup ersetzt und danach auch in die Dropbox übernommen. '
          'Dein jetziger Stand wird vorher automatisch gesichert.',
          style: const TextStyle(height: 1.45),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Zurückspielen')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final res = await _withProgress(context, 'Backup wird zurückgespielt …', () => store.restoreFrom(zip!));
  if (res != null && context.mounted) _done(context, 'Backup vom ${_when.format(res.createdAt)} ist zurückgespielt.');
}

/// Ideen als Markdown samt Anhängen in einer ZIP-Datei.
Future<void> exportEntriesFlow(BuildContext context, List<Entry> entries, String name, {bool byCategory = false}) async {
  final store = AppScope.of(context);
  if (entries.isEmpty) {
    _done(context, 'Hier gibt es keine Ideen zum Exportieren.');
    return;
  }
  final fileName = '${safeFileName(name)}.zip';
  final tmp = await _tempFile(fileName);
  if (!context.mounted) return;
  final items = store.exportItems(entries, byCategory: byCategory);
  final ok = await _withProgress(context, 'Export wird erstellt …', () async {
    await writeMarkdownZip(tmp.path, items);
    return true;
  });
  if (ok != true) return;
  final saved = await _saveForUser(fileName, tmp);
  if (saved && context.mounted) {
    _done(context, entries.length == 1 ? 'Idee exportiert.' : '${entries.length} Ideen exportiert.');
  }
}

/// Eigene Termine als .ics-Datei.
Future<void> exportCalendarFlow(BuildContext context) async {
  final store = AppScope.of(context);
  final events = store.events;
  if (events.isEmpty) {
    _done(context, 'Es gibt noch keine eigenen Termine.');
    return;
  }
  final name = 'Ideenablage-Termine-${_stamp.format(DateTime.now())}.ics';
  final tmp = await _tempFile(name);
  await tmp.writeAsString(eventsToIcs(events));
  final saved = await _saveForUser(name, tmp, mime: 'text/calendar');
  if (saved && context.mounted) _done(context, '${_count(events.length, 'Termin', 'Termine')} exportiert.');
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
          'Ein Backup ist eine ZIP-Datei mit allen Ideen, Dateien, Terminen und Storyboards. '
          'Bewahre es außerhalb der Dropbox auf, z. B. auf einem USB-Stick.',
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
              label: const Text('Backup erstellen'),
            ),
            OutlinedButton.icon(
              onPressed: store.restoring
                  ? null
                  : () async {
                      await restoreFlow(context);
                      setState(() => _auto = null);
                    },
              icon: const Icon(Icons.unarchive_outlined, size: 18),
              label: const Text('Backup zurückspielen'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Exportieren', style: TextStyle(fontWeight: FontWeight.w600, color: pal.ink)),
        const SizedBox(height: 4),
        Text('Zum Weitergeben oder für andere Programme: Ideen als Textdateien (Markdown) mit Anhängen, '
            'Termine als Kalenderdatei (.ics).', style: muted),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => exportEntriesFlow(context, store.entries, 'Ideenablage-Export-${_stamp.format(DateTime.now())}',
                  byCategory: true),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('Alle Ideen exportieren'),
            ),
            OutlinedButton.icon(
              onPressed: () => exportCalendarFlow(context),
              icon: const Icon(Icons.event_outlined, size: 18),
              label: const Text('Termine exportieren'),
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
                  title: Text('Automatische Backups (${list.length})', style: TextStyle(fontWeight: FontWeight.w600, color: pal.ink)),
                  subtitle: Text('Vor jedem Update und vor dem Zurückspielen. Die letzten 3 bleiben auf diesem Gerät.',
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
                        child: const Text('Zurückspielen'),
                      ),
                    ),
                if (_showAuto && list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 4),
                    child: Text('Noch keine automatischen Backups.', style: muted),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
