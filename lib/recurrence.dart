/// Wiederholungen für eigene Termine (wie in Outlook): täglich, wöchentlich an bestimmten
/// Wochentagen, monatlich (am selben Tag oder z. B. „2. Dienstag“), jährlich; jeweils mit
/// Abstand („alle 2 Wochen“) und Ende (nie, an einem Datum, nach X Mal).
library;

import 'i18n.dart';

enum RepeatFreq { daily, weekly, monthly, yearly }

/// Wie ein monatlicher Termin wiederholt wird.
enum MonthMode {
  /// Am gleichen Tag im Monat (z. B. jeden 15.). Gibt es den Tag nicht (31.), am Monatsletzten.
  dayOfMonth,

  /// Am gleichen Wochentag in der gleichen Woche (z. B. jeden 2. Dienstag, oder letzter Freitag).
  weekdayOfMonth,
}

class Repeat {
  Repeat({
    required this.freq,
    this.interval = 1,
    List<int>? weekdays,
    this.monthMode = MonthMode.dayOfMonth,
    this.until,
    this.count,
  }) : weekdays = weekdays ?? [];

  RepeatFreq freq;

  /// Alle [interval] Tage/Wochen/Monate/Jahre (mindestens 1).
  int interval;

  /// Nur wöchentlich: Wochentage 1 (Mo) bis 7 (So). Leer = Wochentag des Starts.
  List<int> weekdays;
  MonthMode monthMode;

  /// Letzter möglicher Tag (einschließlich), null = kein Enddatum.
  DateTime? until;

  /// Anzahl der Termine insgesamt, null = unbegrenzt.
  int? count;

  Map<String, dynamic> toJson() => {
        'freq': freq.name,
        'interval': interval,
        if (weekdays.isNotEmpty) 'weekdays': weekdays,
        'monthMode': monthMode.name,
        if (until != null) 'until': dayKey(until!),
        if (count != null) 'count': count,
      };

  static Repeat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final freq = RepeatFreq.values.where((f) => f.name == raw['freq']).firstOrNull;
    if (freq == null) return null;
    return Repeat(
      freq: freq,
      interval: ((raw['interval'] as num?)?.toInt() ?? 1).clamp(1, 999),
      weekdays: [
        for (final d in (raw['weekdays'] as List? ?? const []))
          if (d is num && d >= 1 && d <= 7) d.toInt(),
      ],
      monthMode: MonthMode.values.where((m) => m.name == raw['monthMode']).firstOrNull ?? MonthMode.dayOfMonth,
      until: parseDayKey(raw['until'] as String?),
      count: (raw['count'] as num?)?.toInt(),
    );
  }

  Repeat copy() => Repeat(
        freq: freq,
        interval: interval,
        weekdays: [...weekdays],
        monthMode: monthMode,
        until: until,
        count: count,
      );
}

/// Tag als Text „2026-12-24“ (für Ausnahmen und Haken einzelner Serientermine).
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? parseDayKey(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
int _daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;

/// Alle Beginn-Zeitpunkte eines Termins, die an Tagen in [from]..[to] (einschließlich) liegen.
/// [start] ist der erste Termin der Serie; Tage in [skip] (siehe [dayKey]) fallen weg,
/// zählen aber für „nach X Mal“ mit (wie in Outlook).
List<DateTime> occurrences(DateTime start, Repeat? r, DateTime from, DateTime to, {Set<String> skip = const {}}) {
  final first = _day(from), last = _day(to);
  final out = <DateTime>[];
  DateTime at(DateTime day) => DateTime(day.year, day.month, day.day, start.hour, start.minute);
  if (r == null) {
    final d = _day(start);
    if (!d.isBefore(first) && !d.isAfter(last) && !skip.contains(dayKey(d))) out.add(start);
    return out;
  }
  final startDay = _day(start);
  final until = r.until == null ? null : _day(r.until!);
  final step = r.interval < 1 ? 1 : r.interval;
  var n = 0;
  bool emit(DateTime day) {
    // true = aufhören
    if (day.isBefore(startDay)) return false;
    if (until != null && day.isAfter(until)) return true;
    if (r.count != null && n >= r.count!) return true;
    n++;
    if (day.isAfter(last)) return true;
    if (!day.isBefore(first) && !skip.contains(dayKey(day))) out.add(at(day));
    return false;
  }

  // Ohne Anzahl kann bis kurz vor [from] gesprungen werden; mit Anzahl muss von vorn gezählt werden.
  final canJump = r.count == null;
  switch (r.freq) {
    case RepeatFreq.daily:
      var i = 0;
      if (canJump && first.isAfter(startDay)) {
        i = (first.difference(startDay).inDays ~/ step);
      }
      for (var g = 0; g < 100000; g++, i++) {
        if (emit(DateTime(startDay.year, startDay.month, startDay.day + i * step))) break;
      }
    case RepeatFreq.weekly:
      final days = (r.weekdays.isEmpty ? [startDay.weekday] : ([...r.weekdays]..sort())).toSet().toList();
      final monday = DateTime(startDay.year, startDay.month, startDay.day - (startDay.weekday - 1));
      var w = 0;
      if (canJump && first.isAfter(monday)) w = first.difference(monday).inDays ~/ 7 ~/ step;
      var stop = false;
      for (var g = 0; g < 20000 && !stop; g++, w++) {
        for (final wd in days) {
          final d = DateTime(monday.year, monday.month, monday.day + w * 7 * step + (wd - 1));
          if (d.isBefore(startDay)) continue;
          if (emit(d)) {
            stop = true;
            break;
          }
        }
      }
    case RepeatFreq.monthly:
      var i = 0;
      if (canJump && first.isAfter(startDay)) {
        final months = (first.year - startDay.year) * 12 + first.month - startDay.month;
        i = months > 1 ? (months - 1) ~/ step : 0;
      }
      final nth = (startDay.day - 1) ~/ 7 + 1; // 1..5
      final isLastWeek = startDay.day + 7 > _daysInMonth(startDay.year, startDay.month);
      for (var g = 0; g < 20000; g++, i++) {
        final m = DateTime(startDay.year, startDay.month + i * step, 1);
        final dim = _daysInMonth(m.year, m.month);
        DateTime d;
        if (r.monthMode == MonthMode.dayOfMonth) {
          d = DateTime(m.year, m.month, startDay.day > dim ? dim : startDay.day);
        } else {
          final firstWd = (startDay.weekday - m.weekday + 7) % 7 + 1;
          var day = firstWd + (nth - 1) * 7;
          if (isLastWeek || day > dim) {
            day = firstWd;
            while (day + 7 <= dim) {
              day += 7;
            }
          }
          d = DateTime(m.year, m.month, day);
        }
        if (emit(d)) break;
      }
    case RepeatFreq.yearly:
      var i = 0;
      if (canJump && first.year > startDay.year + 1) i = (first.year - startDay.year - 1) ~/ step;
      for (var g = 0; g < 5000; g++, i++) {
        final y = startDay.year + i * step;
        final dim = _daysInMonth(y, startDay.month);
        if (emit(DateTime(y, startDay.month, startDay.day > dim ? dim : startDay.day))) break;
      }
  }
  return out;
}

List<String> get weekdayShort => [tr('Mo'), tr('Di'), tr('Mi'), tr('Do'), tr('Fr'), tr('Sa'), tr('So')];
List<String> get weekdayLong => [tr('Montag'), tr('Dienstag'), tr('Mittwoch'), tr('Donnerstag'), tr('Freitag'), tr('Samstag'), tr('Sonntag')];
List<String> get _ordinal => [tr('1.'), tr('2.'), tr('3.'), tr('4.'), tr('letzten')];

/// Kurzbeschreibung, z. B. „Alle 2 Wochen am Mo, Mi · bis 31.12.2026“.
String describeRepeat(Repeat r, DateTime start) {
  final n = r.interval;
  final base = switch (r.freq) {
    RepeatFreq.daily => n == 1 ? tr('Täglich') : tr('Alle {n} Tage', {'n': n}),
    RepeatFreq.weekly =>
      tr('{0} am {1}', {
        '0': n == 1 ? tr('Wöchentlich') : tr('Alle {n} Wochen', {'n': n}),
        '1': (r.weekdays.isEmpty ? [start.weekday] : ([...r.weekdays]..sort())).map((d) => weekdayShort[d - 1]).join(', '),
      }),
    RepeatFreq.monthly =>
      '${n == 1 ? tr('Monatlich') : tr('Alle {n} Monate', {'n': n})} ${monthModeLabel(r.monthMode, start)}',
    RepeatFreq.yearly => n == 1 ? tr('Jährlich') : tr('Alle {n} Jahre', {'n': n}),
  };
  final end = r.until != null
      ? tr(' · bis {0}.{1}.{2}', {'0': r.until!.day, '1': r.until!.month, '2': r.until!.year})
      : (r.count != null ? tr(' · {0} Mal', {'0': r.count}) : '');
  return '$base$end';
}

String monthModeLabel(MonthMode m, DateTime start) {
  if (m == MonthMode.dayOfMonth) return tr('am {0}.', {'0': start.day});
  final isLast = start.day + 7 > _daysInMonth(start.year, start.month);
  final nth = isLast ? 4 : (start.day - 1) ~/ 7;
  return tr('am {0} {1}', {'0': _ordinal[nth], '1': weekdayLong[start.weekday - 1]});
}
