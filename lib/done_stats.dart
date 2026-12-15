import 'store.dart';

/// Kennzahlen für die Statistik-Seite unter „Erledigt“.
class DoneStats {
  DoneStats._(
    this.perDay,
    this.heat,
    this.currentStreak,
    this.longestStreak,
    this.avgIdeaTime,
    this.ideaCount,
    this.unknownTimes,
  );

  /// Erledigt pro Tag, die letzten [days] Tage, ältester zuerst (letzter Wert = heute).
  final List<int> perDay;

  /// Wochentag (0 = Montag) × Tageszeit in 3-Stunden-Blöcken (0 = 0–3 Uhr … 7 = 21–24 Uhr).
  final List<List<int>> heat;

  /// Tage in Folge mit mindestens einem Haken (bis heute; zählt auch, wenn heute noch nichts erledigt ist).
  final int currentStreak, longestStreak;

  /// Durchschnitt von „angelegt“ bis „erledigt“ bei Ideen (null = keine erledigten Ideen).
  final Duration? avgIdeaTime;
  final int ideaCount;

  /// Haken ohne bekannte Uhrzeit (ältere Versionen), fehlen in [heat].
  final int unknownTimes;

  static const days = 30;
  static const blocks = 8;

  factory DoneStats.of(List<DoneItem> items, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

    final perDay = List.filled(days, 0);
    final heat = List.generate(7, (_) => List.filled(blocks, 0));
    final doneDays = <DateTime>{};
    var unknown = 0;
    var ideaTotal = Duration.zero;
    var ideaCount = 0;

    for (final d in items) {
      final day = dayOf(d.doneAt);
      doneDays.add(day);
      final back = _daysBetween(day, today);
      if (back >= 0 && back < days) perDay[days - 1 - back]++;
      if (d.timeKnown) {
        heat[d.doneAt.weekday - 1][d.doneAt.hour ~/ 3]++;
      } else {
        unknown++;
      }
      final e = d.entry;
      if (e != null && e.doneAt != null && e.doneAt!.isAfter(e.createdAt)) {
        ideaTotal += e.doneAt!.difference(e.createdAt);
        ideaCount++;
      }
    }

    // Aktuelle Serie: ab heute rückwärts; ist heute noch nichts erledigt, ab gestern.
    var current = 0;
    var cursor = doneDays.contains(today) ? today : DateTime(today.year, today.month, today.day - 1);
    while (doneDays.contains(cursor)) {
      current++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    // Längste Serie über alle Tage.
    final sorted = doneDays.toList()..sort();
    var longest = 0, run = 0;
    DateTime? prev;
    for (final d in sorted) {
      run = prev != null && _daysBetween(prev, d) == 1 ? run + 1 : 1;
      if (run > longest) longest = run;
      prev = d;
    }

    return DoneStats._(
      perDay,
      heat,
      current,
      longest,
      ideaCount == 0 ? null : Duration(seconds: ideaTotal.inSeconds ~/ ideaCount),
      ideaCount,
      unknown,
    );
  }

  /// Kalendertage von [a] bis [b] (sommerzeitfest).
  static int _daysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}
