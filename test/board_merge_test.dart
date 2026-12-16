import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/board_merge.dart';
import 'package:ideenablage/sync/sync_engine.dart';

import 'sync_test.dart' show FakeRemote;

Map<String, dynamic> card(String id, {double x = 0, String? title}) =>
    {'id': id, 'kind': 'note', 'x': x, 'y': 0, 'title': ?title};

Map<String, dynamic> board(List<Map<String, dynamic>> cards,
        {List<Map<String, dynamic>> groups = const [], List<Map<String, dynamic>> lines = const [], String name = 'B', DateTime? at}) =>
    {
      'id': 'b1',
      'name': name,
      'updatedAt': (at ?? DateTime.utc(2026, 12, 1)).toIso8601String(),
      'cards': cards,
      'groups': groups,
      'lines': lines,
    };

List<String> ids(Map<String, dynamic> b, [String k = 'cards']) => [for (final c in b[k] as List) c['id'] as String];

void main() {
  test('Neue Karten beider Seiten bleiben erhalten', () {
    final base = board([card('a')]);
    final pc = board([card('a'), card('p1'), card('p2')], at: DateTime.utc(2026, 12, 2));
    // Handy hat den alten Stand, nur Karte a verschoben, aber später gespeichert.
    final phone = board([card('a', x: 50)], at: DateTime.utc(2026, 12, 3));
    final m = mergeBoardJson(base, phone, pc);
    expect(ids(m), unorderedEquals(['a', 'p1', 'p2']));
    expect((m['cards'] as List).firstWhere((c) => c['id'] == 'a')['x'], 50);
  });

  test('Löschen gilt nur für unveränderte Teile', () {
    final base = board([card('a'), card('b')]);
    final mine = board([card('b', x: 9)]); // a gelöscht, b geändert
    final theirs = board([card('a'), card('c')], at: DateTime.utc(2026, 12, 5)); // b gelöscht, c neu
    final m = mergeBoardJson(base, mine, theirs);
    expect(ids(m), unorderedEquals(['b', 'c']));
  });

  test('Beide ändern dieselbe Karte: die neuere Seite gewinnt', () {
    final base = board([card('a', title: 'x')]);
    final older = board([card('a', title: 'alt')], at: DateTime.utc(2026, 12, 2));
    final newer = board([card('a', title: 'neu')], at: DateTime.utc(2026, 12, 3));
    expect((mergeBoardJson(base, older, newer)['cards'] as List).single['title'], 'neu');
    expect((mergeBoardJson(base, newer, older)['cards'] as List).single['title'], 'neu');
  });

  test('Pfeile ohne Anfang oder Ende fallen weg, Name wird einzeln zusammengeführt', () {
    final base = board([card('a'), card('b')], lines: [
      {'id': 'l1', 'from': 'a', 'to': 'b'}
    ]);
    final mine = board([card('a'), card('b')], name: 'Neu', lines: [
      {'id': 'l1', 'from': 'a', 'to': 'b'}
    ]);
    final theirs = board([card('a')], lines: [
      {'id': 'l1', 'from': 'a', 'to': 'b'}
    ], at: DateTime.utc(2026, 12, 4));
    final m = mergeBoardJson(base, mine, theirs);
    expect(ids(m), ['a']);
    expect(m['lines'], isEmpty);
    expect(m['name'], 'Neu');
  });

  test('Ohne gemeinsamen Stand wird nichts gelöscht', () {
    final m = mergeBoardJson(null, board([card('a')]), board([card('b')]));
    expect(ids(m), unorderedEquals(['a', 'b']));
  });

  group('Abgleich', () {
    late Directory tmp;
    late FakeRemote remote;
    SyncEngine device(String name) => SyncEngine(
          root: Directory('${tmp.path}/$name/data'),
          stateFile: File('${tmp.path}/$name/state.json'),
          remote: remote,
        );
    File f(String dev) => File('${tmp.path}/$dev/data/boards/b1.json');
    void write(String dev, Map<String, dynamic> b) => (f(dev)..createSync(recursive: true)).writeAsStringSync(jsonEncode(b));
    Map<String, dynamic> read(String dev) => jsonDecode(f(dev).readAsStringSync()) as Map<String, dynamic>;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('boardsync');
      remote = FakeRemote();
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('Großes Board vom PC wird vom alten Handy-Stand nicht überschrieben', () async {
      write('pc', board([card('a')]));
      await device('pc').run();
      await device('handy').run();

      write('pc', board([card('a'), for (var i = 0; i < 10; i++) card('k$i')], at: DateTime.utc(2026, 12, 2)));
      await device('pc').run();
      // Handy verschiebt Karte a auf dem alten Stand und speichert später.
      write('handy', board([card('a', x: 80)], at: DateTime.utc(2026, 12, 3)));
      final r = await device('handy').run();
      expect(r.conflicts, 1);

      final h = read('handy');
      expect(ids(h).length, 11);
      expect((h['cards'] as List).firstWhere((c) => c['id'] == 'a')['x'], 80);
      await device('pc').run();
      expect(ids(read('pc')).length, 11);
      // Danach ist alles gleich, nichts mehr zu tun.
      expect((await device('handy').run()).nothingChanged, isTrue);
      expect((await device('pc').run()).nothingChanged, isTrue);
    });
  });
}
