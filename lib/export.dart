import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import 'models.dart';
import 'worldbuilding.dart';
import 'i18n.dart';

/// Macht aus einem Titel einen Datei-/Ordnernamen, der auf Linux, Android und Windows geht.
String safeFileName(String name, {String? fallback}) {
  var s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'^\.+'), '').trim();
  if (s.length > 80) s = s.substring(0, 80).trim();
  return s.isEmpty ? (fallback ?? tr('Ohne Titel')) : s;
}

/// Eine Idee als lesbarer Markdown-Text (Anhänge liegen daneben im selben Ordner).
String entryToMarkdown(Entry e,
    {String? categoryName, Map<String, String> linkTitles = const {}, EntryType? type, List<String> relations = const [], World? world}) {
  final d = DateFormat(tr('d.M.yyyy'));
  final b = StringBuffer()..writeln('# ${e.title.trim().isEmpty ? tr('Ohne Titel') : e.title.trim()}')..writeln();
  final meta = <String>[
    if (categoryName != null) tr('Kategorie: {categoryName}', {'categoryName': categoryName}),
    tr('Angelegt: {0}', {'0': d.format(e.createdAt)}),
    if (e.done) tr('Erledigt: {0}', {'0': d.format(e.doneAt!)}),
    if (e.pinned) tr('Angeheftet'),
  ];
  b.writeln(meta.join(' · '));
  if (e.tags.isNotEmpty) b.writeln(tr('\nTags: {0}', {'0': e.tags.map((t) => '#$t').join(' ')}));
  if (type != null) {
    final rows = <String>[];
    for (final f in type.fields) {
      final v = f.kind == FieldKind.ref
          ? [for (final id in e.fieldRefs(f.id)) ?linkTitles[id]].join(', ')
          : f.kind == FieldKind.worldDate
              ? worldDateText(e.fieldText(f.id), world)
              : e.fieldText(f.id);
      if (v.isNotEmpty) rows.add('- **${f.name}:** $v');
    }
    b
      ..writeln()
      ..writeln(tr('Typ: {0}', {'0': type.name}));
    if (rows.isNotEmpty) {
      b.writeln();
      rows.forEach(b.writeln);
    }
  }
  if (e.text.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln(e.text.trim());
  }
  if (relations.isNotEmpty) {
    b
      ..writeln()
      ..writeln(tr('## Beziehungen'))
      ..writeln();
    for (final r in relations) {
      b.writeln('- $r');
    }
  }
  final links = [for (final id in e.links) ?linkTitles[id]];
  if (links.isNotEmpty) {
    b
      ..writeln()
      ..writeln(tr('## Verknüpfte Ideen'))
      ..writeln();
    for (final t in links) {
      b.writeln('- $t');
    }
  }
  if (e.files.isNotEmpty) {
    b
      ..writeln()
      ..writeln(tr('## Anhänge'))
      ..writeln();
    for (final f in e.files) {
      b.writeln('- [$f](${Uri.encodeComponent(f)})');
    }
  }
  return b.toString();
}

/// Was in eine Export-ZIP kommt: Ordnername, Markdown-Text und Anhänge (Name → Pfad auf der Platte).
class ExportItem {
  ExportItem(this.folder, this.markdown, this.files);
  final String folder;
  final String markdown;
  final Map<String, String> files;
}

/// Baut die Ordnernamen so, dass gleichnamige Ideen nicht kollidieren („Titel“, „Titel (2)“, …).
List<String> uniqueNames(List<String> names) {
  final seen = <String, int>{};
  return [
    for (final n in names)
      () {
        final key = n.toLowerCase();
        final c = (seen[key] ?? 0) + 1;
        seen[key] = c;
        return c == 1 ? n : '$n ($c)';
      }(),
  ];
}

/// Schreibt die Ideen als Markdown samt Anhängen in die ZIP-Datei [zipPath].
Future<void> writeMarkdownZip(String zipPath, List<ExportItem> items) => Isolate.run(() async {
      final tmp = '$zipPath.tmp';
      final enc = ZipFileEncoder()..create(tmp);
      try {
        for (final it in items) {
          final base = p.posix.basename(it.folder);
          enc.addArchiveFile(ArchiveFile.string('${it.folder}/$base.md', it.markdown));
          for (final f in it.files.entries) {
            final file = File(f.value);
            if (await file.exists()) await enc.addFile(file, '${it.folder}/${f.key}');
          }
        }
      } finally {
        await enc.close();
      }
      await File(tmp).rename(zipPath);
    });

/// Eigene Termine als iCalendar-Datei (.ics), lesbar von Google, Thunderbird, Handy-Kalendern usw.
String eventsToIcs(List<CalEvent> events, {DateTime? now}) {
  String two(int n) => n.toString().padLeft(2, '0');
  String date(DateTime d) => '${d.year.toString().padLeft(4, '0')}${two(d.month)}${two(d.day)}';
  String utc(DateTime d) {
    final u = d.toUtc();
    return '${date(u)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  }

  String esc(String s) =>
      s.replaceAll('\\', '\\\\').replaceAll(';', '\\;').replaceAll(',', '\\,').replaceAll('\r\n', '\\n').replaceAll('\n', '\\n');

  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Ideenablage//DE',
    'CALSCALE:GREGORIAN',
  ];
  final stamp = utc(now ?? DateTime.now());
  for (final ev in events) {
    if (ev.deleted) continue;
    lines
      ..add('BEGIN:VEVENT')
      ..add('UID:${ev.id}@ideenablage')
      ..add('DTSTAMP:$stamp');
    if (ev.allDay) {
      final s = DateTime(ev.start.year, ev.start.month, ev.start.day);
      lines
        ..add('DTSTART;VALUE=DATE:${date(s)}')
        ..add('DTEND;VALUE=DATE:${date(DateTime(s.year, s.month, s.day + ev.dayCount))}');
    } else {
      final d = ev.duration == Duration.zero ? const Duration(hours: 1) : ev.duration;
      lines
        ..add('DTSTART:${utc(ev.start)}')
        ..add('DTEND:${utc(ev.start.add(d))}');
    }
    if (ev.repeat case final r?) {
      final parts = [
        'FREQ=${r.freq.name.toUpperCase()}',
        if (r.interval > 1) 'INTERVAL=${r.interval}',
        if (r.freq == RepeatFreq.weekly)
          'BYDAY=${(r.weekdays.isEmpty ? [ev.start.weekday] : r.weekdays).map((d) => const ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'][d - 1]).join(',')}',
        if (r.freq == RepeatFreq.monthly && r.monthMode == MonthMode.weekdayOfMonth)
          'BYDAY=${ev.start.day + 7 > DateTime(ev.start.year, ev.start.month + 1, 0).day ? -1 : (ev.start.day - 1) ~/ 7 + 1}'
              '${const ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'][ev.start.weekday - 1]}',
        if (r.until != null) 'UNTIL=${date(r.until!)}${ev.allDay ? '' : 'T235959Z'}',
        if (r.count != null) 'COUNT=${r.count}',
      ];
      lines.add('RRULE:${parts.join(';')}');
      for (final k in ev.exDates) {
        final x = parseDayKey(k);
        if (x == null) continue;
        lines.add(ev.allDay
            ? 'EXDATE;VALUE=DATE:${date(x)}'
            : 'EXDATE:${utc(DateTime(x.year, x.month, x.day, ev.start.hour, ev.start.minute))}');
      }
    }
    if (ev.seriesId != null && ev.seriesDate != null) {
      // Einzeln geänderter Termin einer Serie: gleicher Kalender-Schlüssel wie die Serie.
      final x = parseDayKey(ev.seriesDate!);
      final series = events.where((s) => s.id == ev.seriesId).firstOrNull;
      if (x != null && series != null && !series.deleted) {
        lines[lines.indexWhere((l) => l == 'UID:${ev.id}@ideenablage')] = 'UID:${ev.seriesId}@ideenablage';
        lines.add(series.allDay
            ? 'RECURRENCE-ID;VALUE=DATE:${date(x)}'
            : 'RECURRENCE-ID:${utc(DateTime(x.year, x.month, x.day, series.start.hour, series.start.minute))}');
      }
    }
    if (ev.location.trim().isNotEmpty) lines.add('LOCATION:${esc(ev.location.trim())}');
    lines.add('SUMMARY:${esc(ev.title)}');
    if (ev.note.trim().isNotEmpty) lines.add('DESCRIPTION:${esc(ev.note.trim())}');
    if (ev.reminderMinutes != null) {
      lines
        ..add('BEGIN:VALARM')
        ..add('ACTION:DISPLAY')
        ..add('DESCRIPTION:${esc(ev.title)}')
        ..add(_trigger(ev.allDay ? 9 * 60 - ev.reminderMinutes! : -ev.reminderMinutes!))
        ..add('END:VALARM');
    }
    lines.add('END:VEVENT');
  }
  lines.add('END:VCALENDAR');
  return '${lines.map(_fold).join('\r\n')}\r\n';
}

/// Erinnerung relativ zum Beginn in Minuten (ganztägig erinnert die App um 9 Uhr, minus die eingestellte Zeit).
String _trigger(int minutes) => minutes >= 0 ? 'TRIGGER:PT${minutes}M' : 'TRIGGER:-PT${-minutes}M';

/// iCalendar verlangt Zeilen bis höchstens 75 Bytes; längere werden umgebrochen und mit Leerzeichen fortgesetzt.
String _fold(String line) {
  if (utf8.encode(line).length <= 75) return line;
  final out = StringBuffer();
  var count = 0;
  for (final r in line.runes) {
    final ch = String.fromCharCode(r);
    final len = ch.codeUnits.length > 1 ? 4 : (r < 0x80 ? 1 : (r < 0x800 ? 2 : 3));
    if (count + len > 74) {
      out.write('\r\n ');
      count = 1;
    }
    out.write(ch);
    count += len;
  }
  return out.toString();
}
