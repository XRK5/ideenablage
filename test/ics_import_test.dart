import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/ics.dart';
import 'package:ideenablage/store.dart';

const _awb = '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:restmuell-1
DTSTART;VALUE=DATE:20270105
DTEND;VALUE=DATE:20270106
SUMMARY:Restmüll
LOCATION:Musterstraße 1\\, Köln
DESCRIPTION:Tonne bis 6 Uhr rausstellen
END:VEVENT
BEGIN:VEVENT
UID:papier
DTSTART;VALUE=DATE:20270108
DTEND;VALUE=DATE:20270109
RRULE:FREQ=WEEKLY;INTERVAL=4;COUNT=3
SUMMARY:Papier
END:VEVENT
END:VCALENDAR
''';

void main() {
  late Directory tmp;
  late AppStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ics');
    store = AppStore()
      ..root = tmp
      ..cacheDir = Directory('${tmp.path}/cache');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  List<IcsEvent> parse(String raw) => parseIcs(raw, from: DateTime(2026), to: DateTime(2028));

  test('Ort und Beschreibung werden gelesen', () {
    final e = parse(_awb).first;
    expect(e.location, 'Musterstraße 1, Köln');
    expect(e.description, 'Tonne bis 6 Uhr rausstellen');
  });

  test('Import legt eigene Termine an, zweiter Import legt nichts doppelt an', () async {
    final list = parse(_awb);
    expect(list.length, 4);
    final (added, updated) = await store.importIcsEvents(list, reminderMinutes: 1440);
    expect((added, updated), (4, 0));
    expect(store.events.length, 4);
    final rest = store.events.firstWhere((e) => e.title == 'Restmüll');
    expect(rest.allDay, isTrue);
    expect(rest.end, isNull); // eintägig (iCal-Ende = Folgetag)
    expect(rest.reminderMinutes, 1440);
    expect(rest.note, 'Tonne bis 6 Uhr rausstellen');
    expect(File('${tmp.path}/events/${rest.id}.json').existsSync(), isTrue);
    expect(store.alreadyImported(list), 4);

    // Abfuhr verschoben: wird aktualisiert, Haken bleibt.
    rest.doneAt = DateTime(2027, 1, 5);
    final moved = parse(_awb.replaceAll('20270105', '20270107').replaceAll('20270106', '20270108'));
    final (a2, u2) = await store.importIcsEvents(moved);
    expect((a2, u2), (0, 1));
    expect(store.events.length, 4);
    expect(rest.start, DateTime(2027, 1, 7));
    expect(rest.done, isTrue);
  });
}
