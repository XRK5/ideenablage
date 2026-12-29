import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/calendar_file.dart';
import 'package:ideenablage/export.dart';
import 'package:ideenablage/ics.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/store.dart';
import 'package:shared_preferences/shared_preferences.dart';


void main() {
  CalEvent at(String id, DateTime start, {DateTime? end, Repeat? repeat, List<String>? exDates}) =>
      CalEvent(id: id, title: id, start: start, end: end, allDay: false, repeat: repeat, exDates: exDates);

  /// Tage und Uhrzeiten, die ein anderes Programm aus der Datei liest.
  List<String> read(List<CalEvent> events, DateTime from, DateTime to) => [
        for (final e in parseIcs(eventsToIcs(events), from: from, to: to))
          e.start.toIso8601String().substring(0, 16),
      ]..sort();

  List<String> inApp(CalEvent ev, DateTime from, DateTime to) => [
        for (final d in occurrences(ev.start, ev.repeat, from, to, skip: ev.exDates.toSet())) d.toIso8601String().substring(0, 16),
      ];

  test('Serien stehen in der Datei an denselben Tagen und Uhrzeiten wie in der App', () {
    final from = DateTime(2027), to = DateTime(2028, 12, 31);
    for (final ev in [
      at('Zeitumstellung', DateTime(2027, 3, 1, 18), repeat: Repeat(freq: RepeatFreq.weekly, until: DateTime(2027, 11, 8)), exDates: ['2027-04-05']),
      at('Monatsletzter', DateTime(2027, 1, 31, 9), repeat: Repeat(freq: RepeatFreq.monthly, count: 14)),
      at('Am 30.', DateTime(2027, 1, 30, 9), repeat: Repeat(freq: RepeatFreq.monthly, count: 14)),
      at('Letzter Freitag', DateTime(2027, 1, 29, 9), repeat: Repeat(freq: RepeatFreq.monthly, monthMode: MonthMode.weekdayOfMonth, count: 14)),
      at('Start gehört nicht dazu', DateTime(2027, 1, 4, 9), repeat: Repeat(freq: RepeatFreq.weekly, interval: 2, weekdays: [2, 4], count: 9)),
    ]) {
      expect(read([ev], from, to), inApp(ev, from, to), reason: ev.title);
    }
    final leap = at('29. Februar', DateTime(2024, 2, 29, 9), repeat: Repeat(freq: RepeatFreq.yearly));
    expect(read([leap], from, to), ['2027-02-28T09:00', '2028-02-29T09:00']);
  });

  test('Verschobener Einzeltermin gehört zur Serie', () {
    final series = at('Training', DateTime(2027, 1, 5, 18), repeat: Repeat(freq: RepeatFreq.weekly, count: 3), exDates: ['2027-01-12']);
    final moved = CalEvent(
        id: 'x', title: 'Training', start: DateTime(2027, 1, 13, 19), allDay: false, seriesId: 'Training', seriesDate: '2027-01-12');
    expect(eventsToIcs([series, moved]), contains('RECURRENCE-ID:20270112T180000'));
    expect(read([series, moved], DateTime(2027), DateTime(2027, 2)), ['2027-01-05T18:00', '2027-01-13T19:00', '2027-01-19T18:00']);
  });

  test('Kalenderdatei: folgt den Terminen, ohne Erinnerungen, ausgeschaltet leer', () async {
    final tmp = Directory.systemTemp.createTempSync('kalender');
    addTearDown(() => tmp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final store = AppStore()
      ..prefs = await SharedPreferences.getInstance()
      ..root = Directory('${tmp.path}/daten')
      ..cacheDir = Directory('${tmp.path}/app/ics_cache');
    store.cacheDir.createSync(recursive: true);
    final cal = CalendarFile(store), f = CalendarFile.of(store);
    await cal.write();
    expect(f.existsSync(), isFalse);

    store.calendarFile = true;
    final ev = CalEvent(id: 'a', title: 'Zahnarzt', start: DateTime(2027, 1, 5), reminderMinutes: 60);
    await store.saveEvent(ev);
    await cal.write();
    expect(f.readAsStringSync(), allOf(contains('SUMMARY:Zahnarzt'), isNot(contains('VALARM'))));

    // Nichts geändert: die Datei bleibt unberührt (sonst läse KDE sie jedes Mal neu).
    f.setLastModifiedSync(DateTime(2020));
    await cal.write();
    await (CalendarFile(store)).write();
    expect(f.lastModifiedSync(), DateTime(2020));

    await store.deleteEvent(ev);
    await cal.write();
    expect(f.readAsStringSync(), isNot(contains('Zahnarzt')));
    store.calendarFile = false;
    await cal.write();
    expect(f.readAsStringSync(), isNot(contains('VEVENT')));
    expect(f.parent.listSync().whereType<File>().where((x) => x.path.endsWith('.tmp')), isEmpty);
  });
}
