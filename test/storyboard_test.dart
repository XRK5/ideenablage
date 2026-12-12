import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/storyboard_model.dart';

void main() {
  var n = 0;
  String id() => 'id${n++}';

  Board sample() => Board(
        id: 'b1',
        name: 'Roman',
        strands: ['ben'],
        cards: [
          BoardCard(id: 'c1', kind: CardKind.idea, entryId: 'e1', x: 40, y: 60),
          BoardCard(id: 'c2', kind: CardKind.note, text: 'Notiz\nmehr', x: 600, y: 60),
          BoardCard(id: 'c3', kind: CardKind.idea, entryId: 'e3', x: 1200, y: 800),
        ],
        groups: [
          BoardGroup(id: 'g2', x: 560, y: 0, w: 440, h: 400, title: 'Akt 2', color: 0xFF0F766E),
          BoardGroup(id: 'g1', x: 0, y: 0, w: 440, h: 400, title: 'Akt 1', color: 0xFF7C3AED),
        ],
        lines: [BoardLine(id: 'l1', from: 'c1', to: 'c2', color: 0xFFB45309, label: 'danach', style: LineStyle.dashed)],
      );

  test('Board bleibt beim Speichern und Laden gleich, unbekannte Felder bleiben', () {
    final j = sample().toJson();
    j['zukunft'] = 1;
    (j['cards'] as List).first['farbe'] = 'rot';
    final b = Board.fromJson(j);
    expect(b.name, 'Roman');
    expect(b.strands, ['ben']);
    expect(b.cards.length, 3);
    expect(b.card('c2')!.kind, CardKind.note);
    expect(b.card('c2')!.text, 'Notiz\nmehr');
    expect(b.lines.single.style, LineStyle.dashed);
    expect(b.lines.single.label, 'danach');
    expect(b.group('g1')!.title, 'Akt 1');
    final again = b.toJson();
    expect(again['zukunft'], 1);
    expect((again['cards'] as List).first['farbe'], 'rot');
  });

  test('Abschnitt einer Karte und Mitglieder', () {
    final b = sample();
    expect(b.groupAt(b.card('c1')!)!.id, 'g1');
    expect(b.groupAt(b.card('c2')!)!.id, 'g2');
    expect(b.groupAt(b.card('c3')!), isNull);
    expect(b.membersOf(b.group('g1')!).map((c) => c.id), ['c1']);
  });

  test('Eingeklappter Abschnitt versteckt Karten, Linien enden an der Kurzform', () {
    final b = sample();
    final g = b.group('g1')!..collapsed = true;
    expect(b.isHidden(b.card('c1')!), isTrue);
    expect(b.visibleRect(b.card('c1')!), g.pillRect);
    expect(b.isHidden(b.card('c2')!), isFalse);
  });

  test('Einrasten auf 20er-Raster', () {
    expect(snapToGrid(29), 20);
    expect(snapToGrid(31), 40);
    expect(snapToGrid(-9), 0);
  });

  test('Widerstand: Karte bleibt im Abschnitt, bis weit genug gezogen', () {
    const g = Rect.fromLTWH(0, 0, 400, 400);
    const size = Size(200, 112);
    final inside = resistInGroup(g, size, const Offset(200, 200));
    expect(inside.released, isFalse);
    expect(inside.center, const Offset(200, 200));
    final little = resistInGroup(g, size, const Offset(360, 200));
    expect(little.released, isFalse);
    expect(little.center.dx, lessThanOrEqualTo(400 - 12 - 100));
    final far = resistInGroup(g, size, const Offset(600, 200));
    expect(far.released, isTrue);
    expect(far.center, const Offset(600, 200));
  });

  test('Linienende liegt auf dem Kartenrand', () {
    const r = Rect.fromLTWH(0, 0, 200, 100);
    final p = edgePoint(r, const Offset(500, 50), gap: 0);
    expect(p.dx, closeTo(200, .001));
    expect(p.dy, closeTo(50, .001));
    expect(distanceToSegment(const Offset(5, 5), Offset.zero, const Offset(10, 0)), closeTo(5, .001));
  });

  test('Vorlagen legen Abschnitte an', () {
    const colors = [1, 2, 3, 4, 5, 6, 7, 8];
    expect(templateGroups(BoardTemplate.empty, colors, id), isEmpty);
    final acts = templateGroups(BoardTemplate.threeActs, colors, id);
    expect(acts.map((g) => g.title).length, 3);
    final hero = templateGroups(BoardTemplate.heroJourney, colors, id);
    expect(hero.length, 12);
    for (final (i, g) in hero.indexed) {
      expect(g.title, contains(heroStations[i]));
    }
    // keine Überlappung
    for (var i = 0; i < hero.length; i++) {
      for (var k = i + 1; k < hero.length; k++) {
        expect(hero[i].rect.overlaps(hero[k].rect), isFalse);
      }
    }
  });

  test('Zeitleiste: Spalten = Abschnitte von links, Zeilen = Handlungsstränge', () {
    final b = sample();
    final t = buildTimeline(b, (c) => c.id == 'c2' ? ['ben'] : const []);
    expect(t.columns.map((c) => c.main?.id), ['g1', 'g2', null]);
    expect(t.rows.map((r) => r.tag), ['ben', null]);
    expect(t.cells[0][1].cards.map((c) => c.id), ['c2']);
    expect(t.cells[1][0].cards.map((c) => c.id), ['c1']);
    expect(t.cells[1][2].cards.map((c) => c.id), ['c3']);
  });

  test('Zeitleiste: Abschnitt unter einem anderen = gleiche Spalte, mehrere Stränge, Abzweig-Spur', () {
    BoardCard card(String id, double x, double y, {CardKind kind = CardKind.idea, String? target, String? targetCard}) =>
        BoardCard(id: id, kind: kind, x: x, y: y, targetBoardId: target, targetCardId: targetCard);
    final side = Board(id: 'side', name: 'Nebenroute', cards: [
      card('e', 0, 0, kind: CardKind.entry, target: 'main'),
      card('s1', 300, 0),
      card('s2', 600, 0),
      card('r', 900, 0, kind: CardKind.back, target: 'main', targetCard: 'a3'),
    ]);
    final main = Board(
      id: 'main',
      name: 'Haupt',
      strands: ['origin', 'side', 'weg'],
      groups: [
        BoardGroup(id: 'akt1', x: 0, y: 0, w: 400, h: 400, color: 1),
        BoardGroup(id: 'akt2', x: 440, y: 0, w: 400, h: 400, color: 1),
        BoardGroup(id: 'akt3', x: 880, y: 0, w: 400, h: 400, color: 1),
        BoardGroup(id: 'neben', x: 880, y: 440, w: 400, h: 300, color: 1),
      ],
      cards: [
        card('a1', 40, 60),
        card('a2', 480, 60),
        card('a3', 920, 60),
        card('n1', 920, 500),
        card('both', 480, 200),
        card('br', 480, 300, kind: CardKind.branch, target: 'side'),
      ],
      lines: [
        BoardLine(id: 'l1', from: 'a2', to: 'n1', color: 1),
        BoardLine(id: 'l2', from: 'a2', to: 'br', color: 1),
      ],
    );
    final tags = {'a1': ['origin'], 'a2': ['origin'], 'a3': ['origin'], 'n1': ['side'], 'both': ['origin', 'side']};
    final t = buildTimeline(main, (c) => tags[c.id] ?? const [],
        usedTags: {'origin', 'side'}, boardOf: (id) => id == 'side' ? side : null);
    // 3 Spalten: „Neuer Abschnitt“ liegt unter Akt 3
    expect(t.columns.map((c) => c.groups.map((g) => g.id).toList()), [
      ['akt1'],
      ['akt2'],
      ['akt3', 'neben'],
    ]);
    // Unbenutzter Strang „weg“ fällt weg, „Weitere“ ist leer und fällt weg, Abzweig-Spur kommt dazu
    expect(t.rows.map((r) => r.tag ?? r.board?.name), ['origin', 'side', 'Nebenroute']);
    expect(t.cells[0][1].cards.map((c) => c.id), ['a2', 'both']);
    expect(t.cells[1][1].cards.map((c) => c.id), ['both']);
    expect(t.cells[1][2].cards.map((c) => c.id), ['n1']);
    // Abzweig: in Spalte 2, eine Karte + 1 weitere, zurück in Spalte 3 bei a3
    expect(t.cells[2][1].cards.map((c) => c.id), ['s1']);
    expect(t.cells[2][1].more, 1);
    expect(t.cells[2][2].returnsTo?.id, 'a3');
    expect(t.rows[2].from?.id, 'a2');
  });

  test('Karte: eigene Größe und Sprungkarten überstehen JSON', () {
    final c = BoardCard(id: 'x', kind: CardKind.back, x: 1, y: 2, w: 300, h: 150, targetBoardId: 'b', targetCardId: 'c');
    final back = BoardCard.fromJson(c.toJson())!;
    expect(back.kind, CardKind.back);
    expect(back.size, const Size(300, 150));
    expect(back.targetCardId, 'c');
    expect(back.isJump, isTrue);
    final plain = BoardCard.fromJson(BoardCard(id: 'y', kind: CardKind.idea, x: 0, y: 0).toJson())!;
    expect(plain.size, BoardCard.ideaSize);
  });
}
