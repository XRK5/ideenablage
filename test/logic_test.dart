import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/holidays.dart';
import 'package:ideenablage/ics.dart';

void main() {
  test('Ostersonntag', () {
    expect(easterSunday(2026), DateTime(2026, 4, 5));
    expect(easterSunday(2027), DateTime(2027, 3, 28));
  });

  test('NRW-Feiertage 2026', () {
    final names = {for (final h in holidaysFor(2026, 'NW').where((h) => h.official)) h.name: h.date};
    expect(names.length, 11);
    expect(names['Fronleichnam'], DateTime(2026, 6, 4));
    expect(names['Allerheiligen'], DateTime(2026, 11, 1));
    expect(names.containsKey('Reformationstag'), isFalse);
  });

  test('Buß- und Bettag Sachsen', () {
    final h = holidaysFor(2026, 'SN').firstWhere((h) => h.name.startsWith('Buß'));
    expect(h.date, DateTime(2026, 11, 18));
  });

  test('iCal mit Wiederholung und Zeilenumbruch', () {
    const raw = 'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20200315\r\nDTEND;VALUE=DATE:20200316\r\n'
        'RRULE:FREQ=YEARLY\r\nSUMMARY:Geburtstag\\, Anna\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nDTSTART:20261212T170000Z\r\nDTEND:20261212T190000Z\r\nSUMMARY:Weihnachts\r\n markt\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
    final ev = parseIcs(raw, from: DateTime(2026), to: DateTime(2027, 12, 31));
    final bdays = ev.where((e) => e.title == 'Geburtstag, Anna').toList();
    expect(bdays.map((e) => e.start), [DateTime(2026, 3, 15), DateTime(2027, 3, 15)]);
    expect(bdays.first.allDay, isTrue);
    final m = ev.firstWhere((e) => e.title == 'Weihnachtsmarkt');
    expect(m.allDay, isFalse);
    expect(m.start.toUtc().hour, 17);
  });
}
