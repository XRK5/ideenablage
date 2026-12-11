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
    expect(t.columns.map((g) => g?.id), ['g1', 'g2', null]);
    expect(t.rows, ['ben', null]);
    expect(t.cells[0][1].map((c) => c.id), ['c2']);
    expect(t.cells[1][0].map((c) => c.id), ['c1']);
    expect(t.cells[1][2].map((c) => c.id), ['c3']);
  });
}
