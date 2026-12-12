import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/export.dart';
import 'package:ideenablage/models.dart';

List<String> keys(List<DateTime> l) => l.map(dayKey).toList();

void main() {
  test('einmaliger Termin', () {
    final s = DateTime(2026, 12, 12, 10);
    expect(keys(occurrences(s, null, DateTime(2026, 12, 1), DateTime(2026, 12, 31))), ['2026-12-12']);
    expect(occurrences(s, null, DateTime(2026, 12, 13), DateTime(2026, 12, 31)), isEmpty);
  });

  test('täglich alle 2 Tage, 4 Mal', () {
    final r = Repeat(freq: RepeatFreq.daily, interval: 2, count: 4);
    final l = occurrences(DateTime(2026, 12, 1, 9, 30), r, DateTime(2026, 11, 1), DateTime(2027, 1, 31));
    expect(keys(l), ['2026-12-01', '2026-12-03', '2026-12-05', '2026-12-07']);
    expect(l.first.hour, 9);
    expect(l.first.minute, 30);
  });

  test('wöchentlich Mo+Mi mit Enddatum und Ausnahme', () {
    final r = Repeat(freq: RepeatFreq.weekly, weekdays: [1, 3], until: DateTime(2026, 12, 23));
    final l = occurrences(DateTime(2026, 12, 2), r, DateTime(2026, 12, 1), DateTime(2026, 12, 31), skip: {'2026-12-09'});
    expect(keys(l), ['2026-12-02', '2026-12-07', '2026-12-14', '2026-12-16', '2026-12-21', '2026-12-23']);
  });

  test('wöchentlich: Ausnahmen zählen bei "nach X Mal" mit', () {
    final r = Repeat(freq: RepeatFreq.weekly, count: 3);
    final l = occurrences(DateTime(2026, 12, 1), r, DateTime(2026, 12, 1), DateTime(2027, 2, 1), skip: {'2026-12-08'});
    expect(keys(l), ['2026-12-01', '2026-12-15']);
  });

  test('alle 2 Wochen, Sprung in die Zukunft', () {
    final r = Repeat(freq: RepeatFreq.weekly, interval: 2);
    final l = occurrences(DateTime(2026, 1, 5), r, DateTime(2026, 12, 1), DateTime(2026, 12, 31));
    // 5.1.2026 ist ein Montag; alle 14 Tage → 7.12. und 21.12.
    expect(keys(l), ['2026-12-07', '2026-12-21']);
  });

  test('monatlich am 31. → Monatsletzter', () {
    final r = Repeat(freq: RepeatFreq.monthly);
    final l = occurrences(DateTime(2027, 1, 31), r, DateTime(2027, 1, 1), DateTime(2027, 4, 30));
    expect(keys(l), ['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30']);
  });

  test('monatlich am 2. Dienstag', () {
    final r = Repeat(freq: RepeatFreq.monthly, monthMode: MonthMode.weekdayOfMonth);
    // 8.12.2026 = 2. Dienstag im Dezember
    final l = occurrences(DateTime(2026, 12, 8), r, DateTime(2026, 12, 1), DateTime(2027, 3, 31));
    expect(keys(l), ['2026-12-08', '2027-01-12', '2027-02-09', '2027-03-09']);
  });

  test('monatlich am letzten Freitag', () {
    final r = Repeat(freq: RepeatFreq.monthly, monthMode: MonthMode.weekdayOfMonth);
    // 25.12.2026 = letzter Freitag
    final l = occurrences(DateTime(2026, 12, 25), r, DateTime(2026, 12, 1), DateTime(2027, 2, 28));
    expect(keys(l), ['2026-12-25', '2027-01-29', '2027-02-26']);
  });

  test('jährlich am 29.2.', () {
    final r = Repeat(freq: RepeatFreq.yearly);
    final l = occurrences(DateTime(2028, 2, 29), r, DateTime(2028, 1, 1), DateTime(2032, 12, 31));
    expect(keys(l), ['2028-02-29', '2029-02-28', '2030-02-28', '2031-02-28', '2032-02-29']);
  });

  test('Termin mit Ende, Ort und Serie: JSON hin und zurück', () {
    final ev = CalEvent(
      id: 'a',
      title: 'Training',
      start: DateTime(2026, 12, 1, 18),
      allDay: false,
      end: DateTime(2026, 12, 1, 19, 30),
      location: 'Halle',
      repeat: Repeat(freq: RepeatFreq.weekly, weekdays: [2, 4], count: 10),
      exDates: ['2026-12-03'],
      doneDates: ['2026-12-01'],
    );
    final back = CalEvent.fromJson(ev.toJson());
    expect(back.end, ev.end);
    expect(back.location, 'Halle');
    expect(back.repeat!.weekdays, [2, 4]);
    expect(back.repeat!.count, 10);
    expect(back.exDates, ['2026-12-03']);
    expect(back.isDoneOn(DateTime(2026, 12, 1)), isTrue);
    expect(back.isDoneOn(DateTime(2026, 12, 8)), isFalse);
    expect(back.duration, const Duration(minutes: 90));
    expect(back.dayCount, 1);
  });

  test('mehrtägig ganztägig: Tage zählen', () {
    final ev = CalEvent(id: 'b', title: 'Urlaub', start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 27));
    expect(ev.dayCount, 4);
  });

  test('ics-Export mit Serie, Ende und Ort', () {
    final ev = CalEvent(
      id: 'a',
      title: 'Training',
      start: DateTime(2026, 12, 1, 18),
      allDay: false,
      end: DateTime(2026, 12, 1, 19, 30),
      location: 'Halle',
      repeat: Repeat(freq: RepeatFreq.weekly, weekdays: [2, 4], count: 10),
      exDates: ['2026-12-03'],
    );
    final ics = eventsToIcs([ev], now: DateTime.utc(2026, 12, 1));
    expect(ics, contains('RRULE:FREQ=WEEKLY;BYDAY=TU,TH;COUNT=10'));
    expect(ics, contains('LOCATION:Halle'));
    expect(ics, contains('EXDATE:'));
  });
}
