import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/ics.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/sync/remote_list_cache.dart';
import 'package:ideenablage/sync/sync_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_test.dart' show FakeRemote;

/// Nachgebautes Dropbox-list_folder: Änderungen werden ab einem Cursor gesammelt.
class FakeDropboxList {
  final files = <String, (String, String)>{}; // path_lower → (path_display, hash)
  final changes = <Map<String, dynamic>>[]; // Änderungsprotokoll
  final calls = <String>[];
  bool resetCursors = false;

  void put(String display, String hash) {
    files[display.toLowerCase()] = (display, hash);
    changes.add(_file(display, hash));
  }

  void remove(String display) {
    final lower = display.toLowerCase();
    files.removeWhere((k, _) => k == lower || k.startsWith('$lower/'));
    changes.add({'.tag': 'deleted', 'path_lower': lower, 'path_display': display});
  }

  Map<String, dynamic> _file(String display, String hash) => {
        '.tag': 'file',
        'path_lower': display.toLowerCase(),
        'path_display': display,
        'content_hash': hash,
        'server_modified': '2026-12-21T10:00:00Z',
      };

  Future<Map<String, dynamic>> rpc(String endpoint, Map<String, dynamic> args) async {
    calls.add(endpoint);
    if (endpoint == 'files/list_folder') {
      return {
        'entries': [for (final v in files.values) _file(v.$1, v.$2)],
        'cursor': 'c${changes.length}',
        'has_more': false,
      };
    }
    if (resetCursors) throw const ListCursorInvalid();
    final from = int.parse((args['cursor'] as String).substring(1));
    return {'entries': changes.sublist(from), 'cursor': 'c${changes.length}', 'has_more': false};
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('sparsam'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('Dropbox-Liste mit Cursor', () {
    test('Erst ganze Liste, danach nur Änderungen; ohne Änderung wird nichts geschrieben', () async {
      final dbx = FakeDropboxList()
        ..put('/entries/A/entry.json', 'h1')
        ..put('/events/b.json', 'h2');
      final file = File('${tmp.path}/liste.json');
      final cache = RemoteListCache(file, owner: 'x');
      var list = await cache.list(dbx.rpc);
      expect(list.map((f) => f.path), unorderedEquals(['/entries/A/entry.json', '/events/b.json']));
      expect(cache.lastWasFull, isTrue);
      final written = file.lastModifiedSync();
      final cursor = cache.cursor;

      await Future<void>.delayed(const Duration(milliseconds: 20));
      list = await RemoteListCache(file, owner: 'x').list(dbx.rpc);
      expect(dbx.calls.last, 'files/list_folder/continue');
      expect(list.length, 2);
      expect(file.lastModifiedSync(), written, reason: 'keine Änderung → Datei nicht neu geschrieben');

      dbx
        ..put('/events/c.json', 'h3')
        ..put('/events/b.json', 'h2b')
        ..remove('/entries/A');
      final c2 = RemoteListCache(file, owner: 'x');
      list = await c2.list(dbx.rpc);
      expect(c2.lastWasFull, isFalse);
      expect(c2.cursor, isNot(cursor));
      expect({for (final f in list) f.path: f.hash}, {'/events/b.json': 'h2b', '/events/c.json': 'h3'},
          reason: 'gelöschter Ordner nimmt seine Dateien mit');
      expect(dbx.calls.where((c) => c == 'files/list_folder').length, 1);
    });

    test('Ungültiger Cursor, andere Anmeldung oder „fresh“ → ganze Liste', () async {
      final dbx = FakeDropboxList()..put('/a.json', 'h1');
      final file = File('${tmp.path}/liste.json');
      await RemoteListCache(file, owner: 'x').list(dbx.rpc);
      dbx.resetCursors = true;
      final c = RemoteListCache(file, owner: 'x');
      expect((await c.list(dbx.rpc)).length, 1);
      expect(c.lastWasFull, isTrue);
      dbx.resetCursors = false;

      final other = RemoteListCache(file, owner: 'y');
      await other.list(dbx.rpc);
      expect(other.lastWasFull, isTrue);

      final fresh = RemoteListCache(file, owner: 'y');
      await fresh.list(dbx.rpc, fresh: true);
      expect(fresh.lastWasFull, isTrue);
    });

    test('Nach maxAge zur Sicherheit wieder die ganze Liste', () async {
      final dbx = FakeDropboxList()..put('/a.json', 'h1');
      final file = File('${tmp.path}/liste.json');
      await RemoteListCache(file).list(dbx.rpc);
      final c = RemoteListCache(file);
      await c.list(dbx.rpc, now: DateTime.now().add(const Duration(hours: 25)));
      expect(c.lastWasFull, isTrue);
    });
  });

  test('Abgleich ohne Änderung schreibt die Zustandsdatei nicht neu', () async {
    final remote = FakeRemote();
    final root = Directory('${tmp.path}/data')..createSync();
    File('${root.path}/a.json').writeAsStringSync('{"x":1}');
    final state = File('${tmp.path}/state.json');
    SyncEngine engine() => SyncEngine(root: root, stateFile: state, remote: remote);
    await engine().run();
    final first = state.lastModifiedSync();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final r = await engine().run();
    expect(r.nothingChanged, isTrue);
    expect(state.lastModifiedSync(), first);
    File('${root.path}/b.json').writeAsStringSync('{"y":2}');
    await engine().run();
    expect(jsonDecode(state.readAsStringSync())['synced'], contains('b.json'));
  });

  test('Viele Dateien werden gleichzeitig abgeglichen, alle kommen an', () async {
    final remote = FakeRemote();
    final a = Directory('${tmp.path}/a')..createSync();
    for (var i = 0; i < 50; i++) {
      File('${a.path}/events/e$i.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"i":$i}');
    }
    final up = await SyncEngine(root: a, stateFile: File('${tmp.path}/sa.json'), remote: remote).run();
    expect(up.uploaded, 50);
    final b = Directory('${tmp.path}/b')..createSync();
    final down = await SyncEngine(root: b, stateFile: File('${tmp.path}/sb.json'), remote: remote).run();
    expect(down.downloaded, 50);
    expect(File('${b.path}/events/e49.json').readAsStringSync(), '{"i":49}');
  });

  test('iCal-Vergleich ignoriert DTSTAMP und Zeilenenden', () {
    const a = 'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTAMP:20261221T100000Z\r\nSUMMARY:Müll\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
    const b = 'BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTAMP:20261221T113000Z\nSUMMARY:Müll\nEND:VEVENT\nEND:VCALENDAR\n';
    expect(icsContentEqual(a, b), isTrue);
    expect(icsContentEqual(a, b.replaceFirst('Müll', 'Papier')), isFalse);
  });

  group('Neu einlesen', () {
    late AppStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      for (final d in ['types', 'maps', 'entries', 'categories', 'worlds', 'events']) {
        Directory('${tmp.path}/$d').createSync();
      }
      store = AppStore()
        ..root = tmp
        ..cacheDir = Directory('${tmp.path}/cache')
        ..prefs = prefs;
    });

    test('Geänderte Dateien kommen an, Änderungen im Speicher verändern den Zwischenspeicher nicht', () async {
      final ev = CalEvent(id: 'e1', title: 'Alt', start: DateTime(2026, 12, 24), extra: {'liste': [1, 2]});
      final f = File('${tmp.path}/events/e1.json')..writeAsStringSync(jsonEncode(ev.toJson()));
      await store.reload();
      final loaded = store.events.single;
      expect(loaded.title, 'Alt');
      // Im Speicher verändert, aber nicht gespeichert: Beim nächsten Einlesen gilt die Datei.
      loaded.title = 'Nur im Speicher';
      (loaded.extra['liste'] as List).add(3);
      await store.reload();
      expect(store.events.single.title, 'Alt');
      expect(store.events.single.extra['liste'], [1, 2]);

      // Datei von außen geändert (z. B. durch den Abgleich): wird gelesen.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      f.writeAsStringSync(jsonEncode((ev..title = 'Neu vom anderen Gerät').toJson()));
      await store.reload();
      expect(store.events.single.title, 'Neu vom anderen Gerät');

      f.deleteSync();
      await store.reload();
      expect(store.events, isEmpty);
    });

    test('.ics-Import erscheint mit Dateinamen und lässt sich ganz löschen', () async {
      final list = [
        for (var i = 0; i < 5; i++) IcsEvent('Abfuhr $i', DateTime(2027, 1, i + 1), null, true, key: 'u$i'),
      ];
      // Früherer Import ohne Dateinamen.
      await store.importIcsEvents(list.take(2).toList());
      expect(store.icsImports, {null: 2});
      // Gleiche Datei mit Namen erneut: nichts doppelt, Name kommt dazu, nichts „aktualisiert“.
      final (added, updated) = await store.importIcsEvents(list, fileName: 'abfuhr.ics');
      expect((added, updated), (3, 0));
      expect(store.icsImports, {'abfuhr.ics': 5});
      await store.importIcsEvents([IcsEvent('Arzt', DateTime(2027, 2, 1), null, true, key: 'x')], fileName: 'arzt.ics');
      expect(await store.deleteIcsImport('abfuhr.ics'), 5);
      expect(store.icsImports, {'arzt.ics': 1});
      expect(store.events.map((e) => e.title), ['Arzt']);
      await store.reload();
      expect(store.events.map((e) => e.title), ['Arzt'], reason: 'gelöscht auch auf der Platte');
    });
  });
}
