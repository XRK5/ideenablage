import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/category_merge.dart';
import 'package:ideenablage/models.dart';

IdeaCategory cat(String id, String name, {bool deleted = false}) =>
    IdeaCategory(id: id, name: name, color: 0, deleted: deleted);

void main() {
  test('gleichnamige Kategorien werden erkannt, Wahl ist eindeutig', () {
    final a = [cat('b-222', 'Worldbuilding'), cat('a-111', 'Worldbuilding'), cat('x', 'Inspiration'), cat('y', ' inspiration ')];
    final r = findDuplicateCategories(a);
    expect(r, {'b-222': 'a-111', 'y': 'x'});
    // Andere Reihenfolge (anderes Gerät) → gleiches Ergebnis.
    expect(findDuplicateCategories(a.reversed), r);
  });

  test('Standard-ID wird bevorzugt, gelöschte zählen nicht', () {
    final r = findDuplicateCategories([
      cat('0000', 'Worldbuilding'),
      cat(defaultWorldbuildingId, 'Worldbuilding'),
      cat('1111', 'Worldbuilding', deleted: true),
      cat('2222', 'Musik'),
    ]);
    expect(r, {'0000': defaultWorldbuildingId});
  });
}
