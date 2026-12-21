import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../ics.dart';
import '../main.dart';
import 'calendar.dart' show reminderOptions;
import 'theme.dart';

/// .ics-Datei (z. B. Abfuhrkalender) einmalig als eigene Termine übernehmen.
/// Anders als ein Abo: Die Termine werden mit Dropbox abgeglichen und können erinnern.
Future<void> importIcsFile(BuildContext context) async {
  final store = AppScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final picked = await FilePicker.pickFiles(
    dialogTitle: tr('Kalenderdatei wählen'),
    // Android kennt „.ics“ nicht überall als Dateityp: dort jede Datei zulassen.
    type: Platform.isAndroid ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isAndroid ? null : ['ics', 'ical', 'ifb', 'icalendar'],
  );
  final file = picked.firstOrNull;
  if (file == null) return;
  List<IcsEvent> events;
  try {
    final bytes = file.path != null ? await File(file.path!).readAsBytes() : await file.readAsBytes();
    final raw = utf8.decode(bytes, allowMalformed: true);
    if (!raw.contains('BEGIN:VCALENDAR') && !raw.contains('BEGIN:VEVENT')) throw const FormatException();
    final now = DateTime.now();
    // Serien werden in einzelne Termine aufgeklappt: ein Jahr zurück, drei Jahre voraus.
    events = parseIcs(raw, from: DateTime(now.year - 1, now.month, now.day), to: DateTime(now.year + 3, now.month, now.day));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Die Datei ist keine Kalenderdatei (.ics).'))));
    return;
  }
  if (events.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(tr('In der Datei sind keine Termine.'))));
    return;
  }
  const maxEvents = 3000;
  if (events.length > maxEvents) events = events.take(maxEvents).toList();
  if (!context.mounted) return;
  final known = store.alreadyImported(events);
  final allDay = events.every((e) => e.allDay);
  int? reminder = allDay ? 1440 : null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        return AlertDialog(
          title: Text(tr('Termine importieren')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(
                  known == 0
                      ? tr('{n} Termine gefunden.', {'n': events.length})
                      : tr('{n} Termine gefunden, {k} davon schon importiert (werden nur aktualisiert).',
                          {'n': events.length, 'k': known}),
                  style: TextStyle(color: p.muted, height: 1.4),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int?>(
                  initialValue: reminder,
                  decoration: InputDecoration(labelText: tr('Erinnerung für neue Termine')),
                  items: [
                    for (final e in reminderOptions.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => reminder = v),
                ),
                if (reminder != null && events.any((e) => e.allDay))
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr('Bei ganztägigen Terminen gilt 9:00 Uhr als Startzeit.'),
                        style: TextStyle(fontSize: 12, color: p.muted)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Importieren'))),
          ],
        );
      },
    ),
  );
  if (ok != true) return;
  final (added, updated) = await store.importIcsEvents(events, reminderMinutes: reminder, fileName: file.name);
  messenger.showSnackBar(SnackBar(
    content: Text(tr('{a} Termine importiert, {u} aktualisiert.', {'a': added, 'u': updated})),
  ));
}

/// (x) bei einer importierten .ics-Datei: nach Rückfrage alle ihre Termine löschen.
Future<void> deleteIcsImportFlow(BuildContext context, String? fileName, int count) async {
  final store = AppScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final name = fileName ?? tr('Früher importiert (ohne Dateinamen)');
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Importierte Termine löschen?')),
      content: Text(tr('Alle {n} Termine aus „{0}“ werden gelöscht, auf allen Geräten.', {'n': count, '0': name})),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
      ],
    ),
  );
  if (ok != true) return;
  final n = await store.deleteIcsImport(fileName);
  messenger.showSnackBar(SnackBar(content: Text(tr('{n} Termine gelöscht.', {'n': n}))));
}
