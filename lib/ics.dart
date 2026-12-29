// Einfacher iCal-Leser (RFC 5545, nur was für Kalender-Abos gebraucht wird).

import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'dates.dart';
import 'i18n.dart';

class IcsEvent {
  IcsEvent(this.title, this.start, this.end, this.allDay, {this.key = '', this.location = '', this.description = ''});
  final String title;
  final String location;
  final String description;
  final DateTime start;
  final DateTime? end;
  final bool allDay;

  /// Feste Kennung zum Verknüpfen: UID, bei Serienterminen UID + Tag des Termins.
  final String key;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Liest alle Termine und klappt Wiederholungen im Zeitfenster [from]..[to] aus.
///
/// Beachtet: Wochentage (BYDAY, auch „2. Dienstag“ oder „letzter Freitag“), Monatstage, Monate,
/// verschobene oder abgesagte Einzeltermine einer Serie (RECURRENCE-ID) und Zeitzonen (TZID).
List<IcsEvent> parseIcs(String raw, {required DateTime from, required DateTime to}) {
  final events = <_Vevent>[];
  _Vevent? cur;
  var nested = 0; // z. B. VALARM im Termin: hat eigene Felder (SUMMARY, DESCRIPTION, DURATION)
  for (final line in _unfold(raw)) {
    if (line == 'BEGIN:VEVENT') {
      cur = _Vevent();
      nested = 0;
      continue;
    }
    if (line == 'END:VEVENT') {
      if (cur != null) events.add(cur);
      cur = null;
      continue;
    }
    if (cur == null) continue;
    if (line.startsWith('BEGIN:')) {
      nested++;
      continue;
    }
    if (line.startsWith('END:')) {
      if (nested > 0) nested--;
      continue;
    }
    if (nested > 0) continue;
    final p = _Prop.parse(line);
    if (p == null) continue;
    if (p.name == 'EXDATE') {
      for (final v in p.value.split(',')) {
        final d = _parseDate(v, p.params);
        if (d != null) cur.exdates.add(d.$1);
      }
    } else {
      cur.props[p.name] = p;
    }
  }

  // Geänderte oder abgesagte Einzeltermine ersetzen den ursprünglichen Termin der Serie.
  final overridden = <String, Set<String>>{};
  for (final e in events) {
    final rid = e.props['RECURRENCE-ID'];
    final uid = e.uid;
    if (rid == null || uid.isEmpty) continue;
    final d = _parseDate(rid.value, rid.params);
    if (d != null) overridden.putIfAbsent(uid, () => {}).add(_day(d.$1));
  }

  final out = <IcsEvent>[];
  for (final e in events) {
    if ((e.props['STATUS']?.value.trim().toUpperCase() ?? '') == 'CANCELLED') continue;
    final skip = e.props.containsKey('RECURRENCE-ID') ? const <String>{} : (overridden[e.uid] ?? const <String>{});
    out.addAll(_expand(e, skip, from, to));
  }
  return out;
}

class _Vevent {
  final props = <String, _Prop>{};
  final exdates = <DateTime>[];
  String get uid => props['UID']?.value.trim() ?? '';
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

// ---- Zeitzonen ----
bool _tzReady = false;

/// Outlook benutzt Windows-Namen für Zeitzonen.
const _windowsZones = {
  'W. Europe Standard Time': 'Europe/Berlin',
  'Central Europe Standard Time': 'Europe/Budapest',
  'Romance Standard Time': 'Europe/Paris',
  'GMT Standard Time': 'Europe/London',
  'UTC': 'UTC',
  'Eastern Standard Time': 'America/New_York',
  'Pacific Standard Time': 'America/Los_Angeles',
};

/// Zeitzone aus TZID, null = unbekannt (dann gilt die Uhrzeit als Ortszeit).
tz.Location? _location(String? tzid) {
  if (tzid == null || tzid.trim().isEmpty) return null;
  if (!_tzReady) {
    tzdata.initializeTimeZones();
    _tzReady = true;
  }
  final raw = tzid.trim();
  final win = _windowsZones[raw];
  if (win != null) return tz.getLocation(win);
  // Manche Programme schreiben einen Pfad davor, z. B. /mozilla.org/.../Europe/Berlin
  final m = RegExp(r'([A-Za-z_]+/[A-Za-z_\-+0-9]+(?:/[A-Za-z_\-+0-9]+)?)$').firstMatch(raw);
  try {
    return tz.getLocation(m?.group(1) ?? raw);
  } catch (_) {
    return null;
  }
}

/// Wandelt eine Uhrzeit in der Zeitzone [loc] in die Ortszeit dieses Geräts um.
DateTime _toLocal(DateTime wall, tz.Location? loc) {
  if (loc == null) return wall;
  final t = tz.TZDateTime(loc, wall.year, wall.month, wall.day, wall.hour, wall.minute, wall.second);
  return DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch);
}

/// Gibt (Datum in Ortszeit, ganztägig) zurück.
(DateTime, bool)? _parseDate(String v, Map<String, String> params) {
  final w = _parseWall(v, params);
  if (w == null) return null;
  if (w.allDay) return (w.wall, true);
  if (w.utc) return (w.wall.toLocal(), false);
  return (_toLocal(w.wall, _location(params['TZID'])), false);
}

/// Datum so, wie es in der Datei steht (Wanduhrzeit), plus Art.
({DateTime wall, bool allDay, bool utc})? _parseWall(String v, Map<String, String> params) {
  v = v.trim();
  final allDay = params['VALUE'] == 'DATE' || v.length == 8;
  try {
    final y = int.parse(v.substring(0, 4));
    final m = int.parse(v.substring(4, 6));
    final d = int.parse(v.substring(6, 8));
    if (allDay) return (wall: DateTime(y, m, d), allDay: true, utc: false);
    final hh = int.parse(v.substring(9, 11));
    final mm = int.parse(v.substring(11, 13));
    final ss = v.length >= 15 ? int.parse(v.substring(13, 15)) : 0;
    if (v.endsWith('Z')) return (wall: DateTime.utc(y, m, d, hh, mm, ss), allDay: false, utc: true);
    return (wall: DateTime(y, m, d, hh, mm, ss), allDay: false, utc: false);
  } catch (_) {
    return null;
  }
}

/// Dauer aus DURATION (z. B. PT1H30M, P1D).
Duration? _parseDuration(String? v) {
  if (v == null) return null;
  final m = RegExp(r'^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$').firstMatch(v.trim());
  if (m == null) return null;
  int g(int i) => int.tryParse(m.group(i) ?? '') ?? 0;
  final d = Duration(days: g(2) * 7 + g(3), hours: g(4), minutes: g(5), seconds: g(6));
  return m.group(1) == '-' ? -d : d;
}

const _weekdays = {'MO': 1, 'TU': 2, 'WE': 3, 'TH': 4, 'FR': 5, 'SA': 6, 'SU': 7};

/// BYDAY-Eintrag, z. B. „MO“, „2TU“ (2. Dienstag) oder „-1FR“ (letzter Freitag).
class _ByDay {
  _ByDay(this.n, this.weekday);
  final int? n;
  final int weekday;

  static _ByDay? parse(String s) {
    final m = RegExp(r'^([+-]?\d{1,2})?(MO|TU|WE|TH|FR|SA|SU)$').firstMatch(s.trim().toUpperCase());
    if (m == null) return null;
    return _ByDay(m.group(1) == null ? null : int.parse(m.group(1)!), _weekdays[m.group(2)]!);
  }
}

int _daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;

/// Tage eines Monats, die zu BYDAY/BYMONTHDAY passen (ohne Angaben: [fallbackDay], falls es ihn gibt).
List<int> _monthDays(int y, int m, List<_ByDay> byDay, List<int> byMonthDay, int fallbackDay) {
  final len = _daysInMonth(y, m);
  final days = <int>{};
  for (final d in byMonthDay) {
    final day = d > 0 ? d : len + d + 1;
    if (day >= 1 && day <= len) days.add(day);
  }
  if (byDay.isNotEmpty) {
    final fromDays = <int>{};
    for (final b in byDay) {
      final all = [for (var d = 1; d <= len; d++) if (DateTime(y, m, d).weekday == b.weekday) d];
      if (b.n == null) {
        fromDays.addAll(all);
      } else {
        final i = b.n! > 0 ? b.n! - 1 : all.length + b.n!;
        if (i >= 0 && i < all.length) fromDays.add(all[i]);
      }
    }
    if (byMonthDay.isNotEmpty) {
      days.retainAll(fromDays);
    } else {
      days.addAll(fromDays);
    }
  }
  // Gibt es den Tag in diesem Monat nicht (z. B. 31. Februar), fällt der Termin aus (wie bei Google).
  if (byMonthDay.isEmpty && byDay.isEmpty && fallbackDay <= len) days.add(fallbackDay);
  return days.toList()..sort();
}

const _freqs = {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'};

List<IcsEvent> _expand(_Vevent ev, Set<String> skipDays, DateTime from, DateTime to) {
  final props = ev.props;
  final s = props['DTSTART'];
  if (s == null) return const [];
  final startW = _parseWall(s.value, s.params);
  if (startW == null) return const [];
  final loc = startW.allDay || startW.utc ? null : _location(s.params['TZID']);
  // Wanduhrzeit, in der die Serie läuft (bei UTC: Ortszeit dieses Geräts).
  final wallStart = startW.utc ? startW.wall.toLocal() : startW.wall;
  DateTime local(DateTime wall) => startW.allDay || startW.utc ? wall : _toLocal(wall, loc);
  final start = local(wallStart);

  final e = props['DTEND'];
  final endParsed = e == null ? null : _parseDate(e.value, e.params)?.$1;
  final duration = endParsed?.difference(start) ?? _parseDuration(props['DURATION']?.value);
  // Ganztägig: in Tagen rechnen, sonst fehlt bei der Zeitumstellung ein Tag.
  final days = startW.allDay && duration != null
      ? (endParsed != null ? daysBetween(start, endParsed) : (duration.inHours / 24).round())
      : null;
  DateTime? endAt(DateTime d) => duration == null ? null : (days != null ? addDays(d, days) : d.add(duration));
  final title = _unescape(props['SUMMARY']?.value ?? tr('(ohne Titel)'));
  final rrule = props['RRULE']?.value;
  final uid = ev.uid;
  final recId = props['RECURRENCE-ID'];
  final recDate = recId == null ? null : _parseDate(recId.value, recId.params)?.$1;

  String keyFor(DateTime d) {
    if (uid.isEmpty) return 'ohne-uid|$title|${_day(d)}';
    // Geänderter Einzeltermin einer Serie: gleicher Schlüssel wie der ursprüngliche Tag
    if (recDate != null) return '$uid|${_day(recDate)}';
    return rrule == null ? uid : '$uid|${_day(d)}';
  }

  final location = _unescape(props['LOCATION']?.value ?? '').trim();
  final description = _unescape(props['DESCRIPTION']?.value ?? '').trim();
  IcsEvent make(DateTime d) => IcsEvent(title, d, endAt(d), startW.allDay,
      key: keyFor(d), location: location, description: description);

  if (rrule == null) {
    final endOf = endAt(start) ?? start;
    if (start.isAfter(to) || endOf.isBefore(from)) return const [];
    return [make(start)];
  }

  final rule = <String, String>{};
  for (final part in rrule.split(';')) {
    final eq = part.indexOf('=');
    if (eq > 0) rule[part.substring(0, eq).toUpperCase()] = part.substring(eq + 1);
  }
  final freq = rule['FREQ']?.toUpperCase();
  if (!_freqs.contains(freq)) {
    final endOf = endAt(start) ?? start;
    return start.isAfter(to) || endOf.isBefore(from) ? const [] : [make(start)];
  }
  final interval = (int.tryParse(rule['INTERVAL'] ?? '') ?? 1).clamp(1, 1000);
  final count = int.tryParse(rule['COUNT'] ?? '');
  final until = rule['UNTIL'] == null ? null : _parseDate(rule['UNTIL']!, const {})?.$1;
  final byDay = [for (final x in (rule['BYDAY'] ?? '').split(',')) ?_ByDay.parse(x)];
  final byMonthDay = [for (final x in (rule['BYMONTHDAY'] ?? '').split(',')) ?int.tryParse(x)];
  final byMonth = [for (final x in (rule['BYMONTH'] ?? '').split(',')) ?int.tryParse(x)];
  final bySetPos = [for (final x in (rule['BYSETPOS'] ?? '').split(',')) ?int.tryParse(x)];

  DateTime at(int y, int m, int d) => DateTime(y, m, d, wallStart.hour, wallStart.minute, wallStart.second);

  DateTime periodStart(int i) => switch (freq) {
        'DAILY' => DateTime(wallStart.year, wallStart.month, wallStart.day + i * interval),
        'WEEKLY' => DateTime(wallStart.year, wallStart.month, wallStart.day - (wallStart.weekday - 1) + 7 * i * interval),
        'MONTHLY' => DateTime(wallStart.year, wallStart.month + i * interval),
        _ => DateTime(wallStart.year + i * interval),
      };

  /// Alle Termine eines Zeitraums (Tag, Woche, Monat oder Jahr), sortiert.
  List<DateTime> period(int i) {
    final p = periodStart(i);
    switch (freq) {
      case 'DAILY':
        if (byMonth.isNotEmpty && !byMonth.contains(p.month)) return const [];
        if (byDay.isNotEmpty && !byDay.any((b) => b.weekday == p.weekday)) return const [];
        if (byMonthDay.isNotEmpty && !byMonthDay.contains(p.day)) return const [];
        return [at(p.year, p.month, p.day)];
      case 'WEEKLY':
        // Woche beginnt montags (Standard von iCal).
        final wds = byDay.isEmpty ? [wallStart.weekday] : (byDay.map((b) => b.weekday).toSet().toList()..sort());
        return [
          for (final wd in wds)
            if (DateTime(p.year, p.month, p.day + wd - 1) case final d when byMonth.isEmpty || byMonth.contains(d.month))
              at(d.year, d.month, d.day),
        ];
      case 'MONTHLY':
        if (byMonth.isNotEmpty && !byMonth.contains(p.month)) return const [];
        return [for (final d in _monthDays(p.year, p.month, byDay, byMonthDay, wallStart.day)) at(p.year, p.month, d)];
      default: // YEARLY
        final months = byMonth.isNotEmpty
            ? byMonth
            : (byDay.isNotEmpty && byMonthDay.isEmpty ? [for (var m = 1; m <= 12; m++) m] : [wallStart.month]);
        return [
          for (final m in months)
            for (final d in _monthDays(p.year, m, byDay, byMonthDay, wallStart.day)) at(p.year, m, d),
        ];
    }
  }

  // Ohne Anzahl-Begrenzung muss nicht ab dem allerersten Termin gezählt werden: vorspulen.
  var i = 0;
  if (count == null && from.isAfter(start)) {
    final days = from.difference(start).inDays - 7;
    final step = switch (freq) {
      'DAILY' => interval,
      'WEEKLY' => 7 * interval,
      'MONTHLY' => 31 * interval,
      _ => 366 * interval,
    };
    if (days > 0) i = days ~/ step;
  }

  final result = <IcsEvent>[];
  var n = 0;
  final exdays = {for (final x in ev.exdates) _day(x)};
  for (var guard = 0; guard < 20000; guard++, i++) {
    // Zeitraum liegt schon hinter dem Fenster (auch wenn BYMONTH o. Ä. alles ausfiltert).
    if (periodStart(i).isAfter(to)) break;
    var list = period(i);
    if (bySetPos.isNotEmpty && list.isNotEmpty) {
      list = [
        for (final pos in bySetPos)
          if ((pos > 0 ? pos - 1 : list.length + pos) case final k when k >= 0 && k < list.length) list[k],
      ]..sort();
    }
    var done = false;
    for (final w in list) {
      if (w.isBefore(wallStart)) continue;
      final d = local(w);
      if ((until != null && d.isAfter(until)) || (count != null && n >= count) || d.isAfter(to)) {
        done = true;
        break;
      }
      n++;
      final day = _day(d);
      if (exdays.contains(day) || skipDays.contains(day)) continue;
      final endOf = endAt(d) ?? d;
      if (!endOf.isBefore(from.subtract(const Duration(days: 1)))) result.add(make(d));
    }
    if (done) break;
  }
  return result;
}

/// Google schreibt Notizen oft als HTML: Zeilenumbrüche behalten, Formatierung weglassen.
String plainNotes(String s) {
  if (!s.contains('<') && !s.contains('&')) return s.trim();
  return s
      .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ')
      .replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
