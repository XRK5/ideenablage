import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/done_stats.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/store.dart' show DoneItem;

void main() {
  group('Mehrtägige Termine pro Tag abhaken', () {
    final weekend = CalEvent(
      id: 's',
      title: 'Wochenende',
      start: DateTime(2026, 12, 5), // Samstag
      end: DateTime(2026, 12, 6), // Sonntag
      repeat: Repeat(freq: RepeatFreq.weekly),
    );

    test('Samstag abhaken lässt Sonntag offen', () {
      final ev = CalEvent.fromJson(weekend.toJson())
        ..doneDates = ['2026-12-12']
        ..doneTimes = {'2026-12-12': DateTime(2026, 12, 12, 18, 30)};
      final back = CalEvent.fromJson(ev.toJson());
      expect(back.perDay, isTrue);
      expect(back.isDoneOn(DateTime(2026, 12, 12)), isTrue);
      expect(back.isDoneOn(DateTime(2026, 12, 13)), isFalse);
      expect(back.isDoneOn(DateTime(2026, 12, 5)), isFalse);
      expect(back.doneTimes['2026-12-12'], DateTime(2026, 12, 12, 18, 30));
      expect(back.extra.containsKey('doneTimes'), isFalse);
    });

    test('Einmaliger mehrtägiger Termin: alter Haken gilt für alle Tage', () {
      final ev = CalEvent(
        id: 'e',
        title: 'Messe',
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 3),
        doneAt: DateTime(2026, 12, 3, 20),
      );
      expect(ev.perDay, isTrue);
      expect(ev.legacyAllDone, isTrue);
      expect(ev.dayKeys, ['2026-12-01', '2026-12-02', '2026-12-03']);
      expect(ev.isDoneOn(DateTime(2026, 12, 2)), isTrue);
      ev.doneDates = ['2026-12-01'];
      expect(ev.isDoneOn(DateTime(2026, 12, 1)), isTrue);
      expect(ev.isDoneOn(DateTime(2026, 12, 2)), isFalse);
    });

    test('Eintägiger Termin bleibt ein Haken', () {
      final ev = CalEvent(id: 'x', title: 'Arzt', start: DateTime(2026, 12, 1, 10), doneAt: DateTime(2026, 12, 1, 11));
      expect(ev.perDay, isFalse);
      expect(ev.isDoneOn(DateTime(2026, 12, 1)), isTrue);
    });
  });

  group('Statistik', () {
    final now = DateTime(2026, 12, 15, 15);
    DoneItem at(DateTime t, {bool known = true, Entry? entry}) => DoneItem(t, 'x', entry: entry, timeKnown: known);

    test('pro Tag, Serie und aktivste Zeiten', () {
      final items = [
        at(DateTime(2026, 12, 15, 9)), // heute, Dienstag 9 Uhr
        at(DateTime(2026, 12, 14, 20)), // gestern, Montag 20 Uhr
        at(DateTime(2026, 12, 14, 21)),
        at(DateTime(2026, 12, 13, 10), known: false), // vorgestern, Uhrzeit unbekannt
        at(DateTime(2026, 12, 1, 8)), // allein
        at(DateTime(2026, 10, 1, 8)), // außerhalb der 30 Tage
      ];
      final s = DoneStats.of(items, now);
      expect(s.perDay.length, 30);
      expect(s.perDay.last, 1);
      expect(s.perDay[28], 2);
      expect(s.perDay[27], 1);
      expect(s.perDay.fold(0, (a, b) => a + b), 5);
      expect(s.currentStreak, 3);
      expect(s.longestStreak, 3);
      expect(s.heat[1][3], 1); // Dienstag 9–12
      expect(s.heat[0][6], 1); // Montag 18–21
      expect(s.heat[0][7], 1); // Montag 21–24
      expect(s.unknownTimes, 1);
    });

    test('Serie läuft weiter, wenn heute noch nichts erledigt ist', () {
      final s = DoneStats.of([at(DateTime(2026, 12, 14, 9)), at(DateTime(2026, 12, 13, 9))], now);
      expect(s.currentStreak, 2);
      final none = DoneStats.of([at(DateTime(2026, 12, 12, 9))], now);
      expect(none.currentStreak, 0);
      expect(none.longestStreak, 1);
    });

    test('Ø Dauer von angelegt bis erledigt', () {
      final a = Entry(id: 'a', categoryId: 'c', createdAt: DateTime(2026, 12, 1), doneAt: DateTime(2026, 12, 3));
      final b = Entry(id: 'b', categoryId: 'c', createdAt: DateTime(2026, 12, 1), doneAt: DateTime(2026, 12, 5));
      final s = DoneStats.of([at(a.doneAt!, entry: a), at(b.doneAt!, entry: b), at(DateTime(2026, 12, 5))], now);
      expect(s.ideaCount, 2);
      expect(s.avgIdeaTime, const Duration(days: 3));
    });
  });
}
