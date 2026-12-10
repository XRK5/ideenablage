// Einfacher iCal-Leser (RFC 5545, nur was für Kalender-Abos gebraucht wird).

class IcsEvent {
  IcsEvent(this.title, this.start, this.end, this.allDay, {this.key = ''});
  final String title;
  final DateTime start;
  final DateTime? end;
  final bool allDay;

  /// Feste Kennung zum Verknüpfen: UID, bei Serienterminen UID + Tag des Termins.
  final String key;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Liest alle Termine und klappt Wiederholungen im Zeitfenster [from]..[to] aus.
List<IcsEvent> parseIcs(String raw, {required DateTime from, required DateTime to}) {
  final lines = _unfold(raw);
  final out = <IcsEvent>[];
  Map<String, _Prop>? cur;
  final exdates = <DateTime>[];
  for (final line in lines) {
    if (line == 'BEGIN:VEVENT') {
      cur = {};
      exdates.clear();
      continue;
    }
    if (line == 'END:VEVENT') {
      if (cur != null) out.addAll(_expand(cur, List.of(exdates), from, to));
      cur = null;
      continue;
    }
    if (cur == null) continue;
    final p = _Prop.parse(line);
    if (p == null) continue;
    if (p.name == 'EXDATE') {
      for (final v in p.value.split(',')) {
        final d = _parseDate(v, p.params);
        if (d != null) exdates.add(d.$1);
      }
    } else {
      cur[p.name] = p;
    }
  }
  return out;
}

List<String> _unfold(String raw) {
  final result = <String>[];
  for (final l in raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    if ((l.startsWith(' ') || l.startsWith('\t')) && result.isNotEmpty) {
      result[result.length - 1] += l.substring(1);
    } else if (l.isNotEmpty) {
      result.add(l);
    }
  }
  return result;
}

class _Prop {
  _Prop(this.name, this.params, this.value);
  final String name;
  final Map<String, String> params;
  final String value;

  static _Prop? parse(String line) {
    // Doppelpunkt außerhalb von Anführungszeichen suchen
    var inQuote = false;
    var idx = -1;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') inQuote = !inQuote;
      if (ch == ':' && !inQuote) {
        idx = i;
        break;
      }
    }
    if (idx < 0) return null;
    final head = line.substring(0, idx).split(';');
    final params = <String, String>{};
    for (final p in head.skip(1)) {
      final eq = p.indexOf('=');
      if (eq > 0) params[p.substring(0, eq).toUpperCase()] = p.substring(eq + 1).replaceAll('"', '');
    }
    return _Prop(head.first.toUpperCase(), params, line.substring(idx + 1));
  }
}

String _unescape(String s) =>
    s.replaceAll(r'\n', '\n').replaceAll(r'\N', '\n').replaceAll(r'\,', ',').replaceAll(r'\;', ';').replaceAll(r'\\', r'\');

/// Gibt (Datum, ganztägig) zurück.
(DateTime, bool)? _parseDate(String v, Map<String, String> params) {
  v = v.trim();
  final allDay = params['VALUE'] == 'DATE' || v.length == 8;
  try {
    final y = int.parse(v.substring(0, 4));
    final m = int.parse(v.substring(4, 6));
    final d = int.parse(v.substring(6, 8));
    if (allDay) return (DateTime(y, m, d), true);
    final hh = int.parse(v.substring(9, 11));
    final mm = int.parse(v.substring(11, 13));
    final ss = v.length >= 15 ? int.parse(v.substring(13, 15)) : 0;
    if (v.endsWith('Z')) return (DateTime.utc(y, m, d, hh, mm, ss).toLocal(), false);
    // TZID wird als lokale Zeit behandelt (für Deutschland passend)
    return (DateTime(y, m, d, hh, mm, ss), false);
  } catch (_) {
    return null;
  }
}

List<IcsEvent> _expand(Map<String, _Prop> ev, List<DateTime> exdates, DateTime from, DateTime to) {
  final s = ev['DTSTART'];
  if (s == null) return const [];
  final start = _parseDate(s.value, s.params);
  if (start == null) return const [];
  final e = ev['DTEND'];
  final end = e == null ? null : _parseDate(e.value, e.params)?.$1;
  final title = _unescape(ev['SUMMARY']?.value ?? '(ohne Titel)');
  final duration = end?.difference(start.$1);
  final rrule = ev['RRULE']?.value;
  final uid = ev['UID']?.value.trim() ?? '';
  final recId = ev['RECURRENCE-ID'];
  final recDate = recId == null ? null : _parseDate(recId.value, recId.params)?.$1;

  String keyFor(DateTime d) {
    if (uid.isEmpty) return 'ohne-uid|$title|${_day(d)}';
    // Geänderter Einzeltermin einer Serie: gleicher Schlüssel wie der ursprüngliche Tag
    if (recDate != null) return '$uid|${_day(recDate)}';
    return rrule == null ? uid : '$uid|${_day(d)}';
  }

  IcsEvent make(DateTime d) =>
      IcsEvent(title, d, duration == null ? null : d.add(duration), start.$2, key: keyFor(d));

  if (rrule == null) {
    if (start.$1.isAfter(to) || (end ?? start.$1).isBefore(from)) return const [];
    return [make(start.$1)];
  }

  final rule = <String, String>{};
  for (final part in rrule.split(';')) {
    final eq = part.indexOf('=');
    if (eq > 0) rule[part.substring(0, eq).toUpperCase()] = part.substring(eq + 1);
  }
  final freq = rule['FREQ'];
  final interval = int.tryParse(rule['INTERVAL'] ?? '') ?? 1;
  final count = int.tryParse(rule['COUNT'] ?? '');
  final until = rule['UNTIL'] == null ? null : _parseDate(rule['UNTIL']!, const {})?.$1;

  final result = <IcsEvent>[];
  var d = start.$1;
  var n = 0;
  var guard = 0;
  while (guard++ < 5000) {
    if (until != null && d.isAfter(until)) break;
    if (count != null && n >= count) break;
    if (d.isAfter(to)) break;
    final skip = exdates.any((x) => x.year == d.year && x.month == d.month && x.day == d.day);
    if (!skip && !d.isBefore(from.subtract(const Duration(days: 1)))) result.add(make(d));
    n++;
    switch (freq) {
      case 'DAILY':
        d = DateTime(d.year, d.month, d.day + interval, d.hour, d.minute);
      case 'WEEKLY':
        d = DateTime(d.year, d.month, d.day + 7 * interval, d.hour, d.minute);
      case 'MONTHLY':
        d = DateTime(d.year, d.month + interval, start.$1.day, d.hour, d.minute);
      case 'YEARLY':
        d = DateTime(d.year + interval, start.$1.month, start.$1.day, d.hour, d.minute);
      default:
        return result;
    }
  }
  return result;
}
