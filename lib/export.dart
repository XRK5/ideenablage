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
///
/// Uhrzeiten stehen ohne Zeitzone darin, so wie die App sie führt („18:00, wo man gerade ist“): Mit UTC
/// würde eine Serie bei der Zeitumstellung um eine Stunde wandern. Gleiche Termine ergeben immer den
/// gleichen Text. [reminders]: Erinnerungen mitgeben.
String eventsToIcs(List<CalEvent> events, {bool reminders = true}) {
  String two(int n) => n.toString().padLeft(2, '0');
  String date(DateTime d) => '${d.year.toString().padLeft(4, '0')}${two(d.month)}${two(d.day)}';
  String time(DateTime d) => '${date(d)}T${two(d.hour)}${two(d.minute)}00';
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
  final series = {for (final ev in events) if (!ev.deleted && ev.repeat != null) ev.id: ev};
  for (final ev in events) {
    if (ev.deleted) continue;
    final r = ev.repeat;
    var start = ev.start;
    if (r != null) {
      // Gehört der Starttag nicht zur Serie (Start am Montag, „jeden Dienstag“), zählten ihn andere Programme mit.
      final first = occurrences(start, r, start, DateTime(start.year, start.month, start.day + 7 * (r.interval + 1))).firstOrNull;
      if (first == null) continue;
      start = first;
    }
    // Einzeln geänderter Termin einer Serie: gleicher Kalender-Schlüssel wie die Serie.
    final parent = series[ev.seriesId];
    final day = parent == null ? null : parseDayKey(ev.seriesDate);
    lines
      ..add('BEGIN:VEVENT')
      ..add('UID:${day == null ? ev.id : parent!.id}@ideenablage')
      ..add('DTSTAMP:${utc(ev.updatedAt)}');
    if (ev.allDay) {
      lines
        ..add('DTSTART;VALUE=DATE:${date(start)}')
        ..add('DTEND;VALUE=DATE:${date(DateTime(start.year, start.month, start.day + ev.dayCount))}');
    } else {
      lines
        ..add('DTSTART:${time(start)}')
        ..add('DTEND:${time(start.add(ev.duration == Duration.zero ? const Duration(hours: 1) : ev.duration))}');
    }
    // Der Termin am Tag [d] der Serie [s].
    String on(CalEvent s, DateTime d) =>
        s.allDay ? ';VALUE=DATE:${date(d)}' : ':${time(DateTime(d.year, d.month, d.day, s.start.hour, s.start.minute))}';
    if (r != null) {
      lines.add('RRULE:${_rule(ev, r, date)}');
      for (final k in ev.exDates) {
        if (parseDayKey(k) case final x?) lines.add('EXDATE${on(ev, x)}');
      }
    }
    if (day != null) lines.add('RECURRENCE-ID${on(parent!, day)}');
    if (ev.location.trim().isNotEmpty) lines.add('LOCATION:${esc(ev.location.trim())}');
    lines.add('SUMMARY:${esc(ev.title)}');
    if (ev.note.trim().isNotEmpty) lines.add('DESCRIPTION:${esc(ev.note.trim())}');
    if (reminders && ev.reminderMinutes != null) {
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

/// Wiederholung [r] des Termins [ev] als RRULE.
String _rule(CalEvent ev, Repeat r, String Function(DateTime) date) {
  const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  final s = ev.start;
  // Den 31. (30., 29.) gibt es nicht in jedem Monat. Die App nimmt dann den letzten Tag, iCal ließe den Termin
  // ausfallen. Deshalb: der letzte vorhandene Tag ab dem 28.
  final lastOf = 'BYMONTHDAY=${[for (var d = 28; d <= s.day; d++) d].join(',')};BYSETPOS=-1';
  return [
    'FREQ=${r.freq.name.toUpperCase()}',
    if (r.interval > 1) 'INTERVAL=${r.interval}',
    if (r.freq == RepeatFreq.weekly) 'BYDAY=${(r.weekdays.isEmpty ? [s.weekday] : r.weekdays).map((d) => days[d - 1]).join(',')}',
    if (r.freq == RepeatFreq.monthly && r.monthMode == MonthMode.weekdayOfMonth)
      'BYDAY=${s.day + 7 > DateTime(s.year, s.month + 1, 0).day ? -1 : (s.day - 1) ~/ 7 + 1}${days[s.weekday - 1]}'
    else if (r.freq == RepeatFreq.monthly && s.day > 28)
      lastOf,
    if (r.freq == RepeatFreq.yearly && s.month == 2 && s.day == 29) 'BYMONTH=2;$lastOf',
    if (r.until != null) 'UNTIL=${date(r.until!)}${ev.allDay ? '' : 'T235959'}',
    if (r.count != null) 'COUNT=${r.count}',
  ].join(';');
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
