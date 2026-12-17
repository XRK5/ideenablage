import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/board_transfer.dart';
import 'package:ideenablage/entry_filter.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/notifications.dart' show AlarmInfo;
import 'package:ideenablage/storyboard_model.dart';
import 'package:ideenablage/storyboard_prompt.dart';

BoardGroup _g(String id, double x, double y, {String? title}) =>
    BoardGroup(id: id, x: x, y: y, w: 300, h: 200, title: title ?? id, color: 0xFF4F46E5);

BoardCard _c(String id, double x, double y, {String? entry}) =>
    BoardCard(id: id, kind: entry == null ? CardKind.note : CardKind.idea, entryId: entry, text: id, x: x, y: y);

BoardLine _l(String from, String to) => BoardLine(id: '$from>$to', from: from, to: to, color: 0);

void main() {
  group('Zeitleiste nach Abschnitt-Pfeilen', () {
    // Schlange wie in Ricks Screenshot: oben A → B, unten D ← C (C rechts), dann E unter D.
    Board snake({bool arrows = true}) => Board(id: 'b', name: 'B', groups: [
          _g('A', 0, 0),
          _g('B', 400, 0),
          _g('C', 400, 300),
          _g('D', 0, 300),
          _g('E', 0, 600),
        ], lines: [
          if (arrows) ...[_l('A', 'B'), _l('B', 'C'), _l('C', 'D'), _l('D', 'E')],
        ]);

    test('ohne Pfeile wie bisher nach Lage (übereinander = eine Spalte)', () {
      final cols = timelineColumns(snake(arrows: false));
      expect(cols.map((c) => c.groups.map((g) => g.id).join()).toList(), ['ADE', 'BC']);
    });

    test('mit Pfeilen in Pfeilrichtung, jeder Abschnitt eine Spalte', () {
      final cols = timelineColumns(snake());
      expect(cols.map((c) => c.main!.id).toList(), ['A', 'B', 'C', 'D', 'E']);
    });

    test('Karten-Pfeile zählen nicht, Abschnitte ohne Pfeil nach Lage', () {
      final b = snake(arrows: false)
        ..cards.addAll([_c('x', 20, 320), _c('y', 420, 20)])
        ..lines.addAll([_l('x', 'y'), _l('C', 'A')]);
      expect(b.sectionLines.length, 1);
      final order = timelineColumns(b).map((c) => c.main!.id).toList();
      // C → A: A folgt direkt auf C, der Rest nach Lage.
      expect(order.indexOf('A'), order.indexOf('C') + 1);
      expect(order.toSet(), {'A', 'B', 'C', 'D', 'E'});
    });

    test('Kreis bricht nicht ab', () {
      final b = Board(id: 'b', name: 'B', groups: [_g('A', 0, 0), _g('B', 400, 0)], lines: [_l('A', 'B'), _l('B', 'A')]);
      expect(timelineColumns(b).map((c) => c.main!.id).toList(), ['A', 'B']);
    });

    test('Linie zu Abschnitt hat einen Anschluss', () {
      final b = snake();
      expect(b.endpointRect('A'), b.group('A')!.rect);
      expect(b.endpointRect('nichts'), isNull);
    });
  });

  test('Angleichen: häufigste Größe, Reihenfolge zeilenweise, Abschnitt wächst', () {
    final cards = [
      _c('1', 300, 0, entry: 'e1'),
      _c('2', 10, 15, entry: 'e2'),
      _c('3', 0, 300, entry: 'e3')..w = 300,
      _c('4', 640, 5, entry: 'e4'),
    ];
    final r = arrangeCards(cards, area: const Rect.fromLTWH(0, 0, 400, 200));
    final size = BoardCard.ideaSize;
    for (final c in r.cards.values) {
      expect(c.size, size);
    }
    // Erste Zeile: 2, 1, 4 (nach x), dann 3. In 400 breit passt nur eine Spalte.
    expect(r.cards['2']!.top < r.cards['1']!.top, isTrue);
    expect(r.cards['1']!.top < r.cards['4']!.top, isTrue);
    expect(r.area!.height >= 4 * size.height, isTrue);
    final free = arrangeCards(cards);
    // Ohne Abschnitt: so viele Spalten wie die breiteste Zeile (3).
    expect(free.cards['2']!.left < free.cards['1']!.left, isTrue);
    expect(free.cards['3']!.top > free.cards['2']!.top, isTrue);
  });

  test('Angleichen füllt einen großen Abschnitt gleichmäßig', () {
    final size = BoardCard.ideaSize;
    final cards = [for (var i = 0; i < 4; i++) _c('$i', 60.0 + i * 10, 60.0 + i * 5, entry: 'e$i')];
    const area = Rect.fromLTWH(0, 0, 1200, 800);
    final r = arrangeCards(cards, area: area);
    expect(r.area, area); // wächst nicht
    final rects = r.cards.values.toList();
    for (final c in rects) {
      expect(area.deflate(boardGrid * 2).contains(c.topLeft), isTrue);
      expect(c.size, size);
    }
    // 2 x 2, Abstände gleich: links = Mitte = rechts.
    final xs = {for (final c in rects) c.left}.toList()..sort();
    final ys = {for (final c in rects) c.top}.toList()..sort();
    expect(xs.length, 2);
    expect(ys.length, 2);
    final inner = area.deflate(boardGrid * 2);
    final gl = xs[0] - inner.left, gm = xs[1] - xs[0] - size.width, gr = inner.right - xs[1] - size.width;
    expect((gl - gm).abs() <= 1 && (gm - gr).abs() <= 1, isTrue);
  });

  test('Ideen im selben Abschnitt', () {
    final b = Board(id: 'b', name: 'B', groups: [_g('S', 0, 0)], cards: [
      _c('a', 10, 10, entry: 'e1'),
      _c('b', 100, 50, entry: 'e2'),
      _c('n', 50, 50),
      _c('out', 900, 900, entry: 'e3'),
    ]);
    final m = b.sameSection('e1');
    expect(m.length, 1);
    expect(m.values.first, ['e2']);
    expect(b.sameSection('e3'), isEmpty);
  });

  test('Prompt: Anweisung, Abschnitte in Pfeil-Reihenfolge, Verbindungen', () {
    final b = Board(id: 'b', name: 'Netzwerk', groups: [_g('A', 400, 0, title: 'Zwei'), _g('B', 0, 0, title: 'Eins')], cards: [
      _c('k1', 20, 20, entry: 'e1'),
      _c('k2', 420, 20),
    ], lines: [
      _l('B', 'A'),
      _l('k1', 'k2')..label = 'führt zu',
    ]);
    final text = buildBoardPrompt(b, 'Mach was.', (c) {
      if (c.entryId == 'e1') return (title: 'Firewall', text: 'Filtert Pakete', tags: ['netz']);
      return (title: c.text, text: '', tags: const <String>[]);
    });
    expect(text, startsWith('Mach was.\n\nStoryboard: Netzwerk'));
    expect(text.indexOf('## 1. Eins'), lessThan(text.indexOf('## 2. Zwei')));
    expect(text, contains('- Firewall [netz]\n  Filtert Pakete'));
    expect(text, contains('- Firewall → k2 (führt zu)'));
    expect(text, contains('- Eins → Zwei'));
  });

  test('Tag-Filter: alle oder mindestens einer', () {
    final e = Entry(id: '1', categoryId: 'c', tags: ['a']);
    final f = EntryFilter(tags: {'a', 'b'});
    expect(f.matches(e), isFalse);
    f.anyTag = true;
    expect(f.matches(e), isTrue);
  });

  test('Wecker-Kennung hin und zurück', () {
    final info = AlarmInfo('ev1', DateTime(2026, 12, 24, 18, 30), 'Bescherung');
    final back = AlarmInfo.parse(info.payload)!;
    expect(back.eventId, 'ev1');
    expect(back.day, DateTime(2026, 12, 24));
    expect(back.title, 'Bescherung');
    expect(AlarmInfo.parse('irgendwas'), isNull);
    expect(AlarmInfo.parse(null), isNull);
    final ev = CalEvent(id: 'x', title: 't', start: DateTime(2026))..alarm = true;
    expect(CalEvent.fromJson(jsonDecode(jsonEncode(ev.toJson())) as Map<String, dynamic>).alarm, isTrue);
  });

  test('Board-Datei: packen und wieder lesen (mit Idee und Datei)', () async {
    final tmp = await Directory.systemTemp.createTemp('board');
    try {
      final root = Directory('${tmp.path}/daten');
      final entryDir = Directory('${root.path}/entries/e1/files')..createSync(recursive: true);
      File('${root.path}/entries/e1/entry.json').writeAsStringSync(jsonEncode(Entry(id: 'e1', categoryId: 'c1', title: 'Idee').toJson()));
      File('${entryDir.path}/bild.png').writeAsBytesSync([1, 2, 3]);
      final b = Board(id: 'b1', name: 'Mein Board', cards: [_c('k1', 0, 0, entry: 'e1'), _c('n', 0, 200)]);
      final zip = '${tmp.path}/x.$boardFileExtension';
      final n = await exportBoard(root.path, b, [
        {'id': 'c1', 'name': 'Lernen', 'color': 1},
      ], zip);
      expect(n, 1);
      final pkg = await readBoardPackage(zip, Directory('${tmp.path}/aus'));
      expect(pkg.board.name, 'Mein Board');
      expect(pkg.board.cards.length, 2);
      expect(pkg.entryIds, ['e1']);
      expect(pkg.categories.single['name'], 'Lernen');
      expect(File('${pkg.dir.path}/entries/e1/files/bild.png').readAsBytesSync(), [1, 2, 3]);
      // Eine andere Datei wird abgelehnt.
      File('${tmp.path}/kaputt.ideenboard').writeAsStringSync('kein zip');
      await expectLater(readBoardPackage('${tmp.path}/kaputt.ideenboard', Directory('${tmp.path}/aus2')),
          throwsA(isA<BoardTransferException>()));
    } finally {
      await tmp.delete(recursive: true);
    }
  });
}
