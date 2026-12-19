import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/category_merge.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/worldbuilding.dart';

void main() {
  group('Namen erkennen', () {
    final m = NameMatcher({'Arin': 'a', 'König Thalor': 'k', 'Thalor': 't', 'Ux': 'u'});

    test('ganze Wörter, längster Name zuerst, Genitiv', () {
      const text = 'König Thalor traf Arin. Arins Schwert glänzte, Thalor lachte. Marina und Ux nicht.';
      final hits = m.find(text);
      expect(hits.map((h) => (text.substring(h.start, h.end), h.entryId)).toList(), [
        ('König Thalor', 'k'),
        ('Arin', 'a'),
        ('Arins', 'a'),
        ('Thalor', 't'),
      ]);
    });

    test('eigene Idee wird übersprungen', () {
      expect(m.find('Arin und Thalor', exceptId: 'a').map((h) => h.entryId), ['t']);
    });

    test('leerer Matcher findet nichts', () {
      final empty = NameMatcher({'ab': 'x'});
      expect(empty.isEmpty, isTrue);
      expect(empty.find('ab ab'), isEmpty);
    });
  });

  test('Gliederung aus Überschriften', () {
    const text = 'Einleitung\n# Magie\nText\n## Feuer\n### Kosten\n#ohneLeerzeichen';
    final o = outlineOf(text);
    expect(o.map((x) => (x.level, x.title)).toList(), [(1, 'Magie'), (2, 'Feuer'), (3, 'Kosten')]);
    expect(text.substring(o[1].offset).startsWith('## Feuer'), isTrue);
  });

  test('Steckbrief, Teil von und Beziehungen überleben JSON (in extra)', () {
    final e = Entry(id: 'e1', categoryId: 'c', title: 'Arin');
    e.typeId = 'figur';
    e.setField('rolle', 'Heldin');
    e.setField('heimat', ['o1']);
    e.parentId = 'p1';
    e.relations = [Relation(id: 'r1', to: 'e2', kind: 'familie', label: 'Tochter', back: 'Vater')];
    e.noAutoNames = true;
    final back = Entry.fromJson(e.toJson());
    expect(back.typeId, 'figur');
    expect(back.fieldText('rolle'), 'Heldin');
    expect(back.fieldRefs('heimat'), ['o1']);
    expect(back.parentId, 'p1');
    expect(back.relations.single.back, 'Vater');
    expect(back.noAutoNames, isTrue);
    // Leere Werte werden entfernt.
    back.setField('rolle', ' ');
    back.setField('heimat', <String>[]);
    expect(back.extra.containsKey('fields'), isFalse);
  });

  test('Typen und Welten: JSON-Rundreise, unbekannte Felder bleiben', () {
    final t = builtInTypes().first;
    final j = t.toJson()..['zukunft'] = 1;
    final t2 = EntryType.fromJson(j)!;
    expect(t2.fields.map((f) => f.id), t.fields.map((f) => f.id));
    expect(t2.toJson()['zukunft'], 1);
    final w = World(id: 'w', name: 'Eldoria', color: 1, order: 2);
    expect(World.fromJson(w.toJson())!.name, 'Eldoria');
    expect(builtInTypes().length, builtInTypeIds.length);
  });

  test('gleichnamige Kategorien werden nur innerhalb einer Welt zusammengelegt', () {
    final a = IdeaCategory(id: 'a', name: 'Figuren', color: 0);
    final b = IdeaCategory(id: 'b', name: 'Figuren', color: 0);
    setWorldOfCategory(b, 'w2');
    expect(findDuplicateCategories([a, b]), isEmpty);
    final c = IdeaCategory(id: 'c', name: 'Figuren', color: 0);
    setWorldOfCategory(c, 'w2');
    expect(findDuplicateCategories([a, b, c]).length, 1);
    expect(worldOfCategory(a), defaultWorldId);
  });

  test('Beziehung zeigt, was die andere Idee für die betrachtete ist', () {
    final arin = Entry(id: 'a', categoryId: 'c', title: 'Arin');
    final thalor = Entry(id: 't', categoryId: 'c', title: 'Thalor');
    final r = Relation(id: 'r', to: 't', kind: 'familie', label: 'Tochter', back: 'Vater');
    expect(RelationView(owner: arin, relation: r, other: thalor, outgoing: true).label, 'Vater');
    expect(RelationView(owner: arin, relation: r, other: arin, outgoing: false).label, 'Tochter');
    final plain = Relation(id: 'p', to: 't', kind: 'freundschaft');
    expect(RelationView(owner: arin, relation: plain, other: thalor, outgoing: true).label, relationKindLabel('freundschaft'));
  });
}
