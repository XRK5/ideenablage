import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/ics.dart';
import 'package:ideenablage/models.dart';

void main() {
  test('iCal-Schlüssel: Einzeltermin = UID, Serie = UID + Tag, geänderter Serientermin = ursprünglicher Tag', () {
    const raw = 'BEGIN:VCALENDAR\r\n'
        'BEGIN:VEVENT\r\nUID:einzel@google.com\r\nDTSTART:20261212T170000Z\r\nSUMMARY:Markt\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nUID:serie@google.com\r\nDTSTART;VALUE=DATE:20261201\r\nRRULE:FREQ=WEEKLY;COUNT=3\r\nSUMMARY:Sport\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nUID:serie@google.com\r\nRECURRENCE-ID;VALUE=DATE:20261208\r\nDTSTART;VALUE=DATE:20261209\r\nSUMMARY:Sport (verschoben)\r\nEND:VEVENT\r\n'
        'END:VCALENDAR\r\n';
    final ev = parseIcs(raw, from: DateTime(2026), to: DateTime(2027));
    expect(ev.firstWhere((e) => e.title == 'Markt').key, 'einzel@google.com');
    expect(ev.where((e) => e.title == 'Sport').map((e) => e.key),
        ['serie@google.com|2026-12-01', 'serie@google.com|2026-12-08', 'serie@google.com|2026-12-15']);
    expect(ev.firstWhere((e) => e.title == 'Sport (verschoben)').key, 'serie@google.com|2026-12-08');
  });

  test('Termin speichert verknüpfte Ideen', () {
    final ev = CalEvent(id: 't1', title: 'Treffen', start: DateTime(2026, 12, 12), entryIds: ['a', 'b']);
    final back = CalEvent.fromJson(ev.toJson());
    expect(back.entryIds, ['a', 'b']);
    // Alte Termine ohne Feld
    final old = CalEvent.fromJson({'id': 't2', 'title': 'Alt', 'start': '2026-01-01T00:00:00Z'});
    expect(old.entryIds, isEmpty);
  });

  test('Idee speichert Google-Termine mit Titel und Datum', () {
    final e = Entry(id: 'e1', categoryId: 'c', calendarLinks: [
      CalendarLink(key: 'uid|2026-12-08', title: 'Sport', start: DateTime(2026, 12, 8), allDay: true),
    ]);
    final back = Entry.fromJson(e.toJson());
    expect(back.calendarLinks.single.key, 'uid|2026-12-08');
    expect(back.calendarLinks.single.title, 'Sport');
    expect(back.calendarLinks.single.start, DateTime(2026, 12, 8));
    expect(back.extra.containsKey('calendarLinks'), isFalse);
  });
}
