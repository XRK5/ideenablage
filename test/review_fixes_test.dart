import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/storyboard_model.dart';
import 'package:ideenablage/worldbuilding.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Rückwärts zählendes Zeitalter: 300 v. F. vor 100 v. F.', () {
    final w = World(id: 'w', name: 'W', color: 0)
      ..eras = [Era(id: 'a', name: 'Vor dem Fall', short: 'v. F.', backwards: true), Era(id: 'b', name: 'Nach', short: 'n. F.')];
    final back = World.fromJson(w.toJson())!;
    expect(back.eras.first.backwards, isTrue);
    expect(back.eras.last.backwards, isFalse);
    final list = ['a|100', 'b|5', 'a|300'].map((s) => WorldDate.parse(s)!).toList()
      ..sort((p, q) {
        final (a1, b1) = p.key(back);
        final (a2, b2) = q.key(back);
        return a1 != a2 ? a1.compareTo(a2) : b1.compareTo(b2);
      });
    expect(list.map((d) => d.raw), ['a|300', 'a|100', 'b|5']);
  });

  group('Welten im Store', () {
    late Directory tmp;
    late AppStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('review');
      for (final d in AppStore.dataSubfolders) {
        Directory('${tmp.path}/$d').createSync();
      }
      store = AppStore()
        ..root = tmp
        ..cacheDir = Directory('${tmp.path}/cache')
        ..prefs = prefs;
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('Kategorie einer unbekannten Welt bleibt in der ersten Welt sichtbar', () async {
      final c = await store.addCategory('Waise', 0xFF67E8F9);
      c.extra['worldId'] = 'gibt-es-nicht';
      await store.saveCategory(c);
      final e = await store.createEntry(c.id);
      expect(store.categoriesIn(defaultWorldId).map((x) => x.id), contains(c.id));
      expect(store.worldOfEntry(e), defaultWorldId);
    });

    test('Neue Idee/Notiz im Storyboard einer zweiten Welt bleibt in dieser Welt', () async {
      final w = await store.addWorld('Eldoria', 0xFF67E8F9);
      store.currentWorldId = w.id;
      final b = await store.createBoard('Plot', BoardTemplate.empty);
      expect(store.boardWorld(b), w.id);
      expect(store.categoryWorld(store.category(await store.newIdeaCategoryIn(w.id))), w.id);
      final card = BoardCard(id: 'n', kind: CardKind.note, text: 'Titel\nText', x: 0, y: 0);
      b.cards.add(card);
      final e = await store.convertNoteToIdea(b, card);
      expect(store.worldOfEntry(e), w.id);
    });

    test('Welt löschen: gleichnamige Kategorie wird umbenannt, Zeitalter ziehen mit', () async {
      await store.addCategory('Figuren', 0xFF67E8F9);
      final w = await store.addWorld('Eldoria', 0xFF67E8F9);
      w.eras = [Era(id: 'era1', name: 'Nach dem Fall', short: 'n. F.')];
      await store.saveWorld(w);
      final figs = await store.addCategory('Figuren', 0xFF67E8F9, worldId: w.id);
      final e = await store.createEntry(figs.id);
      e.typeId = 'ereignis';
      e.setField('weltdatum', 'era1|245');
      await store.saveEntry(e);
      await store.deleteWorld(w);
      final names = store.categoriesIn(defaultWorldId).map((c) => c.name).toList();
      expect(names.where((n) => n == 'Figuren').length, 1);
      expect(names, contains('Figuren 2'));
      expect(store.world(defaultWorldId)!.era('era1')?.short, 'n. F.');
    });
  });
}
