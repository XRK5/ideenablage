import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/ics.dart';

String cal(String body) => 'BEGIN:VCALENDAR\r\n${body}END:VCALENDAR\r\n';
String ev(String lines) => 'BEGIN:VEVENT\r\n${lines.trim().split('\n').map((l) => '${l.trim()}\r\n').join()}END:VEVENT\r\n';

List<DateTime> starts(String raw, String title, {DateTime? from, DateTime? to}) => parseIcs(cal(raw),
        from: from ?? DateTime(2026), to: to ?? DateTime(2027, 12, 31))
    .where((e) => e.title == title)
    .map((e) => e.start)
    .toList()
  ..sort();

void main() {
  test('Wöchentlich an mehreren Tagen (Mo + Mi)', () {
    final s = starts(ev('''
      UID:a
      DTSTART;VALUE=DATE:20261207
      RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=4
      SUMMARY:Sport'''), 'Sport');
    expect(s, [DateTime(2026, 12, 7), DateTime(2026, 12, 9), DateTime(2026, 12, 14), DateTime(2026, 12, 16)]);
  });

  test('Jeden Werktag', () {
    final s = starts(ev('''
      UID:b
      DTSTART;VALUE=DATE:20261211
      RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;UNTIL=20261216
      SUMMARY:Arbeit'''), 'Arbeit');
    expect(s, [DateTime(2026, 12, 11), DateTime(2026, 12, 14), DateTime(2026, 12, 15), DateTime(2026, 12, 16)]);
  });

  test('Jeden 2. Dienstag und letzten Freitag im Monat', () {
    final s = starts(ev('''
      UID:c
      DTSTART;VALUE=DATE:20261208
      RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=3
      SUMMARY:Stammtisch'''), 'Stammtisch');
    expect(s, [DateTime(2026, 12, 8), DateTime(2027, 1, 12), DateTime(2027, 2, 9)]);
    final f = starts(ev('''
      UID:d
      DTSTART;VALUE=DATE:20261225
      RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=2
      SUMMARY:Letzter'''), 'Letzter');
    expect(f, [DateTime(2026, 12, 25), DateTime(2027, 1, 29)]);
  });

  test('Monatlich am 31. fällt in kurzen Monaten aus statt zu verrutschen', () {
    final s = starts(ev('''
      UID:e
      DTSTART;VALUE=DATE:20270131
      RRULE:FREQ=MONTHLY;COUNT=3
      SUMMARY:Miete'''), 'Miete');
    expect(s, [DateTime(2027, 1, 31), DateTime(2027, 3, 31), DateTime(2027, 5, 31)]);
  });

  test('Verschobener und abgesagter Einzeltermin ersetzen den Serientermin', () {
    final raw = ev('''
      UID:s
      DTSTART:20261201T180000Z
      RRULE:FREQ=WEEKLY;COUNT=3
      SUMMARY:Probe''') +
        ev('''
      UID:s
      RECURRENCE-ID:20261208T180000Z
      DTSTART:20261209T180000Z
      SUMMARY:Probe''') +
        ev('''
      UID:s
      RECURRENCE-ID:20261215T180000Z
      DTSTART:20261215T180000Z
      STATUS:CANCELLED
      SUMMARY:Probe''');
    final s = starts(raw, 'Probe');
    expect(s.map((d) => d.toUtc().day), [1, 9]);
  });

  test('Zeitzone wird umgerechnet', () {
    final s = starts(ev('''
      UID:z
      DTSTART;TZID=America/New_York:20261212T090000
      SUMMARY:Call'''), 'Call');
    expect(s.single.toUtc(), DateTime.utc(2026, 12, 12, 14));
  });

  test('Alte tägliche Serie wird im Fenster gefunden', () {
    final s = starts(ev('''
      UID:t
      DTSTART;VALUE=DATE:19900101
      RRULE:FREQ=DAILY
      SUMMARY:Tag'''), 'Tag', from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 3));
    expect(s.where((d) => !d.isBefore(DateTime(2026, 12, 1))), [DateTime(2026, 12, 1), DateTime(2026, 12, 2), DateTime(2026, 12, 3)]);
  });
}
