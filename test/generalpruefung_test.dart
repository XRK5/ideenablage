// Fehler aus der Generalüberprüfung vom Dezember 2026 (v1.25.0), damit sie nicht wiederkommen.
// Zeitumstellung: am besten mit TZ=Europe/Berlin laufen lassen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/ics.dart';
import 'package:ideenablage/main.dart';
import 'package:ideenablage/map_assets.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/notifications.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/storyboard_model.dart';
import 'package:ideenablage/sync/sync_engine.dart';
import 'package:ideenablage/sync/sync_service.dart';
import 'package:ideenablage/ui/calendar.dart';
import 'package:ideenablage/ui/event_dialog.dart';
import 'package:ideenablage/ui/relations.dart';
import 'package:ideenablage/ui/storyboard.dart';
import 'package:ideenablage/ui/theme.dart';
import 'package:ideenablage/ui/world_maps.dart';
import 'package:ideenablage/worldbuilding.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_test.dart' show FakeRemote;

late Directory tmp;
late AppStore store;

Future<AppStore> newStore(Directory root) async {
  final prefs = await SharedPreferences.getInstance();
  for (final d in AppStore.dataSubfolders) {
    Directory('${root.path}/$d').createSync();
  }
  Directory('${root.path}/cache').createSync();
  final s = AppStore()
    ..root = root
    ..cacheDir = Directory('${root.path}/cache')
    ..prefs = prefs;
  s.sync = SyncService(s);
  return s;
}

/// Zeigt [page] in einem 1200×900-Fenster.
Future<void> show(WidgetTester t, Widget page, {Size size = const Size(1200, 900), bool settle = true}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    store: store,
    reminders: Reminders(store),
    child: MaterialApp(theme: buildTheme(Palette.light), home: Scaffold(body: page)),
  ));
  settle ? await t.pumpAndSettle() : await t.pump();
}

/// Dateizugriffe laufen in Widget-Tests nur hier.
Future<T> io<T>(WidgetTester t, Future<T> Function() f) async => (await t.runAsync(f)) as T;

Future<WorldMap> mapWithImage() async {
  final m = await store.createMap('Karte', null);
  await store.setMapImageBytes(m, 'bild.jpg', File('assets/parchment/parchmentAncient.jpg').readAsBytesSync());
  await store.saveMap(m);
  return m;
}

String ics(String body) => 'BEGIN:VCALENDAR\r\n$body\r\nEND:VCALENDAR\r\n';
List<IcsEvent> parse(String body) => parseIcs(ics(body), from: DateTime(2026), to: DateTime(2028));

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'de';
    await initializeDateFormatting('de');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pruefung');
    store = await newStore(tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('Leere Ideen', () {
    test('Nur wirklich leere Ideen dürfen verschwinden', () async {
      final c = await store.addCategory('Figuren', 0xFF67E8F9);
      Future<Entry> neu(void Function(Entry e) f) async {
        final e = await store.createEntry(c.id);
        f(e);
        await store.saveEntry(e);
        return e;
      }

      expect(store.isDisposable(await neu((_) {})), isTrue);
      expect(store.isDisposable(await neu((e) => e.typeId = 'figur')), isFalse);
      expect(store.isDisposable(await neu((e) => e.setField('alter', '30'))), isFalse);
      expect(store.isDisposable(await neu((e) => e.tags = ['x'])), isFalse);
      expect(store.isDisposable(await neu((e) => e.reminderAt = DateTime(2027))), isFalse);
      expect(store.isDisposable(await neu((e) => e.pinned = true)), isFalse);
      final leer = await neu((_) {});
      final andere = await neu((e) => e.title = 'A');
      await store.addLink(andere, leer);
      expect(store.isDisposable(leer), isFalse, reason: 'eine andere Idee verweist darauf');
    });
  });

  group('Landkarten', () {
    test('Vorgemerkte Stempel überstehen das Neu-Einlesen und werden beim Schließen gespeichert', () async {
      final m = await store.createMap('Karte', null);
      m.stamps.add(MapStamp(id: 's1', asset: mapStamps.first.id, x: .5, y: .5, size: .1));
      store.touchMap(m);
      await store.reload();
      expect(store.map(m.id), same(m));
      expect(m.stamps.length, 1);
      await store.commitEdits();
      final other = await newStore2();
      expect(other.map(m.id)!.stamps.length, 1);
    });

    test('Kommt gleichzeitig ein neuer Stand, wird zusammengeführt', () async {
      final m = await store.createMap('Karte', null);
      final other = await newStore2();
      final o = other.map(m.id)!;
      o.pins.add(MapPin(id: 'p1', x: .1, y: .1));
      await other.saveMap(o);
      m.stamps.add(MapStamp(id: 's1', asset: mapStamps.first.id, x: .5, y: .5, size: .1));
      store.touchMap(m);
      await store.reload();
      expect(m.pins.map((x) => x.id), ['p1']);
      expect(m.stamps.map((x) => x.id), ['s1']);
    });

    test('Schalter aus: verwerfen; Umbenennen nimmt verworfene Änderungen nicht mit', () async {
      final m = await store.createMap('Karte', null);
      m.stamps.add(MapStamp(id: 's1', asset: mapStamps.first.id, x: .5, y: .5, size: .1));
      store
        ..touchMap(m)
        ..holdMap(m.id, true);
      m.name = 'Neu';
      await store.saveMapProps(m, {'name'});
      final other = await newStore2();
      expect(other.map(m.id)!.name, 'Neu');
      expect(other.map(m.id)!.stamps, isEmpty);
      await store.commitEdits();
      await store.leaveMap(m.id);
      expect(m.stamps, isEmpty);
      expect(m.name, 'Neu');
    });

    testWidgets('Zwei Finger zoomen, setzen aber keinen Stempel', (t) async {
      final m = await io(t, mapWithImage);
      await show(t, const WorldMapsPage(), settle: false);
      for (var i = 0; i < 6; i++) {
        await io(t, () => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump();
      }
      await t.pumpAndSettle();
      await t.tap(find.text('Stempel').first);
      await t.pumpAndSettle();
      final a = await t.startGesture(const Offset(400, 500), pointer: 1);
      final b = await t.startGesture(const Offset(440, 500), pointer: 2);
      await b.moveTo(const Offset(560, 500));
      await t.pump();
      await b.up();
      await a.up();
      await t.pump();
      expect(m.stamps, isEmpty);
      // Ein einzelnes Tippen setzt weiterhin einen.
      await t.tapAt(const Offset(420, 520));
      await t.pump();
      expect(m.stamps.length, 1);
      await t.pumpWidget(const SizedBox());
      await io(t, () => Future<void>.delayed(const Duration(milliseconds: 100)));
      expect(store.isMapDirty(m.id), isFalse, reason: 'beim Verlassen gespeichert');
    });
  });

  testWidgets('Beziehungsnetz: Zwei-Finger-Zoom öffnet kein Menü', (t) async {
    await io(t, () async {
      final c = await store.addCategory('Figuren', 0xFF67E8F9);
      final e = await store.createEntry(c.id);
      e
        ..title = 'Mira'
        ..typeId = 'figur';
      await store.saveEntry(e);
      final net = await store.createRelationNet('Netz');
      net.cards.add(BoardCard(id: 'k', kind: CardKind.idea, entryId: e.id, x: 0, y: 0));
      await store.saveBoard(net);
    });
    await show(t, const RelationsPage());
    final at = t.getCenter(find.text('Mira')) - const Offset(0, 30);
    final a = await t.startGesture(at, pointer: 1);
    final b = await t.startGesture(at + const Offset(60, 0), pointer: 2);
    await b.moveBy(const Offset(40, 0));
    await b.up();
    await a.up();
    await t.pumpAndSettle();
    expect(find.text('Idee öffnen'), findsNothing);
    await t.tapAt(t.getCenter(find.text('Mira')) - const Offset(0, 40));
    await t.pumpAndSettle();
    expect(find.text('Idee öffnen'), findsOneWidget);
  });

  testWidgets('Storyboard: Seitenfeld übernimmt Änderungen von außen', (t) async {
    late Entry e;
    await io(t, () async {
      final c = await store.addCategory('Plot', 0xFF67E8F9);
      e = await store.createEntry(c.id);
      e
        ..title = 'Anfang'
        ..text = 'alt';
      await store.saveEntry(e);
      final b = await store.createBoard('Board', BoardTemplate.empty);
      b.cards.add(BoardCard(id: 'k', kind: CardKind.idea, entryId: e.id, x: 0, y: 0));
      await store.saveBoard(b);
    });
    await show(t, StoryboardPage(boardId: null, onBoard: (_) {}));
    await t.tap(find.text('Anfang').first, warnIfMissed: false, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.text('Bearbeiten'));
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'alt'), findsOneWidget);
    // Woanders geändert („Dateien & mehr“).
    await io(t, () async {
      e.text = 'neu von woanders';
      await store.saveEntry(e);
    });
    await t.pump();
    expect(find.widgetWithText(TextField, 'neu von woanders'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Anfang'), 'Anfang 2');
    await t.pump(const Duration(seconds: 1));
    await io(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(store.entry(e.id)!.title, 'Anfang 2');
    expect(store.entry(e.id)!.text, 'neu von woanders');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  group('Speichern und Abgleich', () {
    test('Zwei gleichzeitige Speicherungen derselben Idee stören sich nicht', () async {
      final c = await store.addCategory('A', 0);
      final e = await store.createEntry(c.id);
      final all = <Future<void>>[];
      for (var i = 0; i < 20; i++) {
        e.title = 'Stand $i';
        all.add(store.saveEntry(e));
      }
      await Future.wait(all);
      expect((await newStore2()).entry(e.id)!.title, 'Stand 19');
      expect(Directory('${tmp.path}/entries/${e.id}').listSync().length, 1);
    });

    test('Konflikt: die ältere Fassung einer Idee bleibt als Kopie', () async {
      final remote = FakeRemote();
      final (pc, handy) = twoDevices(remote);
      void write(SyncEngine s, String text, int day) => File('${s.root.path}/entries/e1/entry.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'id': 'e1',
          'title': 'Drache',
          'text': text,
          'reminderAt': '2027-01-01T10:00:00Z',
          'updatedAt': DateTime.utc(2026, 12, day).toIso8601String(),
        }));
      write(pc, 'Anfang', 1);
      await pc.run();
      await handy.run();
      write(pc, 'vom PC', 3);
      write(handy, 'vom Handy', 2);
      await handy.run();
      final r = await pc.run();
      expect((r.conflicts, r.copies), (1, 1));
      expect(r.toString(), contains('1 ältere Fassung als Kopie'));
      await handy.run();
      for (final d in [pc, handy]) {
        final all = [
          for (final x in Directory('${d.root.path}/entries').listSync())
            jsonDecode(File('${x.path}/entry.json').readAsStringSync()) as Map<String, dynamic>,
        ]..sort((a, b) => (a['title'] as String).compareTo(b['title'] as String));
        expect(all.map((e) => e['text']), ['vom PC', 'vom Handy']);
        expect(all.last['title'], 'Drache (ältere Fassung)');
        expect(all.last['links'], ['e1']);
        expect(all.last['reminderAt'], isNull);
      }
      expect((await pc.run()).nothingChanged, isTrue);
      expect((await handy.run()).nothingChanged, isTrue);
    });

    test('Konflikt ohne Textverlust macht keine Kopie', () {
      final a = {'id': 'e', 'title': 'T', 'text': 'x', 'tags': ['a'], 'pinned': true};
      expect(SyncEngine.olderCopy('entries/e/entry.json', a, {...a, 'pinned': false, 'tags': <String>[]}), isNull);
      expect(SyncEngine.olderCopy('entries/e/entry.json', a, {...a, 'text': ''}), isNull);
      expect(SyncEngine.olderCopy('events/e.json', {'title': 'T', 'start': '1'}, {'title': 'T', 'start': '2'}), isNotNull);
      expect(SyncEngine.olderCopy('categories/e.json', {'title': 'T'}, {'title': 'U'}), isNull);
    });

    test('Landkarte auf zwei Geräten geändert: zusammengeführt', () async {
      final remote = FakeRemote();
      final (pc, handy) = twoDevices(remote);
      void write(SyncEngine s, List<String> pins, int day) => File('${s.root.path}/maps/m.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'id': 'm',
          'name': 'K',
          'pins': [for (final x in pins) {'id': x, 'x': .5, 'y': .5}],
          'updatedAt': DateTime.utc(2026, 12, day).toIso8601String(),
        }));
      write(pc, ['a'], 1);
      await pc.run();
      await handy.run();
      write(pc, ['a', 'pc'], 3);
      write(handy, ['handy'], 2);
      await handy.run();
      await pc.run();
      await handy.run();
      final j = jsonDecode(File('${handy.root.path}/maps/m.json').readAsStringSync()) as Map<String, dynamic>;
      expect([for (final x in j['pins'] as List) (x as Map)['id']], unorderedEquals(['pc', 'handy']));
    });

    test('Verworfenes Board: neu angelegte Ideen verschwinden mit, Name bleibt gespeichert', () async {
      await store.addCategory('A', 0);
      final b = await store.createBoard('Alt', BoardTemplate.empty);
      final note = BoardCard(id: 'n', kind: CardKind.note, text: 'Titel', x: 0, y: 0);
      b.cards.add(note);
      final e = await store.convertNoteToIdea(b, note);
      store.holdBoard(b.id, true);
      b.name = 'Neu';
      await store.saveBoardProps(b, {'name'});
      final other = await newStore2();
      expect(other.board(b.id)!.name, 'Neu');
      expect(other.board(b.id)!.cards, isEmpty);
      await store.discardBoard(b.id);
      expect(store.entry(e.id)!.deleted, isTrue);
      expect(b.cards, isEmpty);
      expect(b.name, 'Neu');
    });
  });

  group('Kalender', () {
    test('Erinnerung im Google-Termin (VALARM) ändert den Titel nicht', () {
      final e = parse('BEGIN:VEVENT\r\nUID:a\r\nDTSTART:20270105T100000\r\nDTEND:20270105T110000\r\nSUMMARY:Zahnarzt\r\n'
              'LOCATION:Praxis\r\nBEGIN:VALARM\r\nACTION:EMAIL\r\nSUMMARY:Alarm notification\r\nDESCRIPTION:This is an event reminder\r\n'
              'DURATION:P3D\r\nTRIGGER:-P0DT0H30M0S\r\nEND:VALARM\r\nDESCRIPTION:Karte mitnehmen\r\nEND:VEVENT')
          .single;
      expect(e.title, 'Zahnarzt');
      expect(e.description, 'Karte mitnehmen');
      expect(e.end, DateTime(2027, 1, 5, 11));
    });

    ExternalEvent ext(IcsEvent e) => ExternalEvent(
        title: e.title, start: e.start, end: e.end, allDay: e.allDay, key: e.key, feed: IcsFeed(name: 'G', url: 'u', color: 0));

    test('Mehrtägiger Google-Termin mit Uhrzeit steht an jedem Tag', () {
      store.externalEvents = [
        ext(parse('BEGIN:VEVENT\r\nUID:a\r\nDTSTART:20270105T180000\r\nDTEND:20270107T120000\r\nSUMMARY:Messe\r\nEND:VEVENT').single),
      ];
      for (final (day, n) in [(4, 0), (5, 1), (6, 1), (7, 1), (8, 0)]) {
        expect(store.itemsOn(DateTime(2027, 1, day)).where((i) => i.kind == DayItemKind.external).length, n, reason: '$day.');
      }
      final last = store.itemsOn(DateTime(2027, 1, 7)).firstWhere((i) => i.kind == DayItemKind.external);
      expect((last.dayNo, last.dayCount, last.time), (3, 3, null));
    });

    test('Zeitumstellung 28.03.2027: kein Tag geht verloren', () {
      final e = ext(parse('BEGIN:VEVENT\r\nUID:a\r\nDTSTART;VALUE=DATE:20270327\r\nDTEND;VALUE=DATE:20270330\r\nSUMMARY:Reise\r\nEND:VEVENT').single);
      expect(e.dayCount, 3);
      expect(e.end, DateTime(2027, 3, 30));
      final ev = CalEvent(id: 'x', title: 'Reise', start: DateTime(2027, 3, 27), end: DateTime(2027, 3, 29));
      expect(ev.dayCount, 3);
      expect(ev.duration.inDays, 2);
      expect(addDays(DateTime(2027, 3, 29), -1), DateTime(2027, 3, 28));
      expect(remindAt(DateTime(2027, 3, 28, 10), false, 1440), DateTime(2027, 3, 27, 10));
    });

    test('Alles mit Uhrzeit steht der Reihe nach, Ganztägiges davor', () async {
      final c = await store.addCategory('A', 0);
      await store.createEvent('Spät', DateTime(2027, 1, 5, 20), allDay: false);
      await store.createEvent('Früh', DateTime(2027, 1, 5, 8), allDay: false);
      await store.createEvent('Ganztägig', DateTime(2027, 1, 5));
      final e = await store.createEntry(c.id);
      e
        ..title = 'Erinnerung'
        ..reminderAt = DateTime(2027, 1, 5, 12);
      await store.saveEntry(e);
      store.externalEvents = [
        for (final (h, n) in [(15, 'G15'), (9, 'G9')])
          ExternalEvent(title: n, start: DateTime(2027, 1, 5, h), allDay: false, feed: IcsFeed(name: 'G', url: 'u', color: 0)),
      ];
      store.showIdeasInCalendar = false;
      expect(store.itemsOn(DateTime(2027, 1, 5)).map((i) => i.label), ['Ganztägig', 'Früh', 'G9', 'Erinnerung', 'G15', 'Spät']);
    });

    test('Entferntes Kalender-Abo: Termine sind sofort weg', () {
      final f = IcsFeed(name: 'G', url: 'u', color: 0);
      store.feeds = [f];
      store.externalEvents = [ExternalEvent(title: 'x', start: DateTime(2027, 1, 5), allDay: true, feed: f)];
      store.feeds = [IcsFeed(name: 'Neu', url: 'u', color: 1, reminderMinutes: 60)];
      expect(store.externalEvents.single.feed.name, 'Neu');
      expect(store.feeds.single.reminderMinutes, 60);
      store.feeds = [];
      expect(store.externalEvents, isEmpty);
    });

    test('Erinnerung nennt den richtigen Tag', () {
      String text(int minutes, {bool allDay = false}) {
        final start = allDay ? DateTime(2027, 1, 5) : DateTime(2027, 1, 5, 10);
        return Reminders.reminderText(remindAt(start, allDay, minutes), start, allDay, '');
      }

      expect(text(30), 'Termin heute um 10:00 Uhr');
      expect(text(1440), 'Termin morgen um 10:00 Uhr');
      expect(text(1440, allDay: true), 'Termin morgen');
      expect(text(0, allDay: true), 'Termin heute');
      expect(text(2880), contains('Termin am '));
    });

    test('Google-Notizen ohne HTML', () {
      expect(plainNotes('Zeile 1<br>Zeile 2 &amp; <a href="https://x.de">Link</a>'), 'Zeile 1\nZeile 2 & Link');
      expect(plainNotes('a < b'), 'a < b');
    });

    testWidgets('Serie auf einen anderen Wochentag schieben', (t) async {
      final ev = CalEvent(
        id: 's',
        title: 'Sport',
        start: DateTime(2027, 1, 5), // Dienstag
        repeat: Repeat(freq: RepeatFreq.weekly, weekdays: [2]),
        exDates: ['2027-01-12'],
      );
      await io(t, () => store.saveEvent(ev));
      await show(t, Builder(builder: (c) => TextButton(onPressed: () => showEventDialog(c, existing: ev, occurrence: ev.start), child: const Text('auf'))));
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithIcon(OutlinedButton, Icons.event).first);
      await t.pumpAndSettle();
      await t.tap(find.text('6'));
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();
      await t.tap(find.text('Alle Termine'));
      await t.pump();
      await io(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(ev.repeat!.weekdays, [3]);
      expect(ev.start, DateTime(2027, 1, 6));
      expect(ev.exDates, ['2027-01-13']);
      expect(occurrences(ev.start, ev.repeat, DateTime(2027, 1, 1), DateTime(2027, 1, 31), skip: ev.exDates.toSet()).map((d) => d.day),
          [6, 20, 27]);
    });

    testWidgets('Leerer Titel wird gemeldet, Klick daneben fragt nach', (t) async {
      await show(t, Builder(builder: (c) => TextButton(onPressed: () => showEventDialog(c, day: DateTime(2027, 1, 5)), child: const Text('auf'))));
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();
      expect(find.text('Bitte einen Titel eingeben.'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Zahnarzt');
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(find.text('Änderungen speichern?'), findsOneWidget);
      await t.tap(find.text('Zurück'));
      await t.pumpAndSettle();
      expect(find.text('Zahnarzt'), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      await t.tap(find.text('Verwerfen'));
      await t.pumpAndSettle();
      expect(find.text('Neuer Termin'), findsNothing);
      expect(store.events, isEmpty);
      // Ohne Änderung schließt der Klick daneben sofort.
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      expect(find.text('Neuer Termin'), findsNothing);
    });

    testWidgets('Pfeiltasten blättern, Tagesfeld geht mit, Doppelklick legt Termin an, Stand bleibt', (t) async {
      calendarRequest.value = DateTime(2027, 1, 31);
      await show(t, const CalendarPage());
      expect(find.text('Sonntag, 31. Januar'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(find.text('Februar 2027'), findsOneWidget);
      expect(find.text('Sonntag, 28. Februar'), findsOneWidget);
      // Andere Ansicht und zurück: gleicher Monat.
      await t.pumpWidget(const SizedBox());
      await show(t, const CalendarPage());
      expect(find.text('Februar 2027'), findsOneWidget);
      await t.tap(find.text('10').first);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.text('10').first);
      await t.pumpAndSettle();
      expect(find.text('Neuer Termin'), findsOneWidget);
    });
  });
}

/// Dropbox-Attrappe aus sync_test.dart, zwei Geräte.
(SyncEngine, SyncEngine) twoDevices(FakeRemote remote) {
  SyncEngine on(String n) => SyncEngine(root: Directory('${tmp.path}/$n')..createSync(), stateFile: File('${tmp.path}/$n-state/state.json'), remote: remote);
  return (on('pc'), on('handy'));
}

/// Zweites Gerät bzw. Neustart: liest dieselben Dateien frisch ein.
Future<AppStore> newStore2() async {
  final s = AppStore()
    ..root = store.root
    ..cacheDir = store.cacheDir
    ..prefs = store.prefs;
  s.sync = SyncService(s);
  await s.reload();
  return s;
}
