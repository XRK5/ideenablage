import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/entry_filter.dart';
import 'package:ideenablage/intake.dart';
import 'package:ideenablage/models.dart';

Entry _e(String id, {String title = '', List<String> tags = const [], bool pinned = false, int day = 1, List<String> files = const []}) =>
    Entry(id: id, categoryId: 'c', title: title, tags: [...tags], pinned: pinned, createdAt: DateTime(2026, 1, day))
      ..files = [...files];

void main() {
  test('Neue Felder werden gelesen, unbekannte bleiben erhalten', () {
    final e = Entry.fromJson({
      'id': 'a',
      'categoryId': 'c',
      'tags': ['#Drachen ', 'drachen', 'Magie'],
      'links': ['b', 'b'],
      'pinned': true,
      'zukunftsFeld': {'x': 1},
    });
    expect(e.tags, ['drachen', 'magie']);
    expect(e.links, ['b']);
    expect(e.pinned, isTrue);
    expect(e.toJson()['zukunftsFeld'], {'x': 1});
  });

  test('Alte Datei ohne neue Felder', () {
    final e = Entry.fromJson({'id': 'a', 'categoryId': 'c', 'title': 'Alt'});
    expect(e.tags, isEmpty);
    expect(e.links, isEmpty);
    expect(e.pinned, isFalse);
  });

  test('normalizeTag', () {
    expect(normalizeTag('  #Welt   Bau '), 'welt bau');
  });

  test('Filter und Sortierung, Angeheftete oben', () {
    final list = [
      _e('1', title: 'Beta', tags: ['magie'], day: 1),
      _e('2', title: 'alpha', tags: ['magie', 'drachen'], day: 2, files: ['bild.PNG']),
      _e('3', title: 'Gamma', day: 3, pinned: true),
    ];
    final f = EntryFilter();
    expect(f.apply(list).map((e) => e.id), ['3', '2', '1']);
    f.sort = EntrySort.title;
    expect(f.apply(list).map((e) => e.id), ['3', '2', '1']);
    f.sort = EntrySort.oldest;
    expect(f.apply(list).map((e) => e.id), ['3', '1', '2']);
    f.tags = {'magie'};
    expect(f.apply(list).map((e) => e.id), ['1', '2']);
    f.tags = {'magie', 'drachen'};
    expect(f.apply(list).map((e) => e.id), ['2']);
    f.clear();
    f.onlyImages = true;
    expect(f.apply(list).map((e) => e.id), ['2']);
    f.clear();
    expect(f.apply(list, query: 'DRACHEN').map((e) => e.id), ['2']);
  });

  test('Geteilter Text wird zu Titel und Text', () {
    expect(sharedToEntry(text: 'https://example.org/x'), (title: '', text: 'https://example.org/x'));
    expect(sharedToEntry(text: 'Notiz', subject: 'Artikel'), (title: 'Artikel', text: 'Notiz'));
    expect(sharedToEntry(text: 'Überschrift\nZeile 2\nZeile 3'), (title: 'Überschrift', text: 'Zeile 2\nZeile 3'));
    expect(sharedToEntry(text: 'Ein Satz'), (title: '', text: 'Ein Satz'));
  });
}
