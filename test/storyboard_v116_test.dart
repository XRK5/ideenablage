import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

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

  test('Angleichen ohne Abschnitt: häufigste Größe, Reihenfolge zeilenweise', () {
    final cards = [
      _c('1', 300, 0, entry: 'e1'),
      _c('2', 10, 15, entry: 'e2'),
      _c('3', 0, 300, entry: 'e3')..w = 300,
      _c('4', 640, 5, entry: 'e4'),
    ];
    final free = arrangeCards(cards);
    for (final c in free.cards.values) {
      expect(c.size, BoardCard.ideaSize);
    }
    // So viele Spalten wie die breiteste Zeile (3): 2, 1, 4, dann 3.
    expect(free.cards['2']!.left < free.cards['1']!.left, isTrue);
    expect(free.cards['3']!.top > free.cards['2']!.top, isTrue);
    expect(free.area, isNull);
  });

  test('Angleichen im Abschnitt: alle gleich groß, füllen ihn gleichmäßig', () {
    final cards = [for (var i = 0; i < 4; i++) _c('$i', 60.0 + i * 10, 60.0 + i * 5, entry: 'e$i')..w = 150.0 + i * 40];
    const area = Rect.fromLTWH(0, 0, 1200, 800);
    final r = arrangeCards(cards, area: area);
    final rects = r.cards.values.toList();
    expect(rects.map((c) => c.size).toSet().length, 1);
    final size = rects.first.size;
    // 2 × 2, Karten deutlich größer als Standard, Abschnitt bleibt etwa gleich groß.
    expect({for (final c in rects) c.left}.length, 2);
    expect({for (final c in rects) c.top}.length, 2);
    expect(size.width > BoardCard.ideaSize.width * 2, isTrue);
    expect((r.area!.width - area.width).abs() <= boardGrid * 2, isTrue);
    expect(r.area!.height <= area.height + boardGrid, isTrue);
    for (final c in rects) {
      expect(r.area!.contains(c.topLeft) && r.area!.contains(c.bottomRight), isTrue);
    }
    // Keine Überlappungen.
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse);
      }
    }
  });

  test('Angleichen: zu kleiner Abschnitt wächst, zu großer schrumpft', () {
    final many = [for (var i = 0; i < 9; i++) _c('$i', i * 10.0, 0, entry: 'e$i')];
    final small = fillArea(many.map((c) => c.id).toList(), const Rect.fromLTWH(100, 100, 300, 200));
    expect(small.area.topLeft, const Offset(100, 100));
    expect(small.area.width > 300 && small.area.height > 200, isTrue);
    expect(small.area.width < 3 * small.area.height, isTrue); // keine lange Zeile
    for (final c in small.cards.values) {
      expect(c.width >= BoardCard.minSize.width && c.height >= BoardCard.minSize.height, isTrue);
      expect(small.area.contains(c.bottomRight), isTrue);
    }
    final one = fillArea(['x'], const Rect.fromLTWH(0, 0, 3000, 2000));
    final c = one.cards['x']!;
    expect(c.width <= BoardCard.maxSize.width && c.height <= BoardCard.maxSize.height, isTrue);
    expect(one.area.width < 3000 && one.area.height < 2000, isTrue);
  });

  test('Freie Stelle: nicht auf Karten, nicht in Abschnitten, nah an der Mitte', () {
    const size = Size(200, 112);
    expect(freeSpot(size, const Offset(500, 500), []), const Offset(400, 440));
    final taken = [const Rect.fromLTWH(200, 200, 600, 600), const Rect.fromLTWH(820, 400, 200, 100)];
    final at = freeSpot(size, const Offset(500, 500), taken);
    final r = at & size;
    for (final t in taken) {
      expect(r.overlaps(t.inflate(boardGrid * 2)), isFalse);
    }
    expect((r.center - const Offset(500, 500)).distance < 600, isTrue);
  });

  test('Karte rastet im Abschnitt auf freien Rasterplatz ein', () {
    // Abschnitt mit zwei gleich großen Karten nebeneinander, dritte wird schief auf die erste fallen gelassen.
    final a = _c('a', 40, 40)..w = 200..h = 120;
    final b = _c('b', 270, 40)..w = 200..h = 120;
    final n = _c('n', 60, 60);
    const area = Rect.fromLTWH(0, 0, 760, 360);
    final r = slotInSection(n, area, [a, b]);
    expect(r.card.size, const Size(200, 120));
    expect(r.card.overlaps(a.rect) || r.card.overlaps(b.rect), isFalse);
    // Nächster freier Platz im Raster: unter a (gleiche Spalte) oder rechts neben b (gleiche Zeile).
    expect(r.card.left == 40 || r.card.top == 40, isTrue);
    expect(r.area, area);
    // Abschnitt voll: neue Zeile, Abschnitt wächst nach unten.
    final full = slotInSection(n, const Rect.fromLTWH(0, 0, 500, 200), [a, b]);
    expect(full.card.top, 40 + 120 + fillGap);
    expect(full.area.bottom >= full.card.bottom, isTrue);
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
