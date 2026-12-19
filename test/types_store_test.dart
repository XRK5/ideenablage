import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/store.dart';

void main() {
  late Directory tmp;
  late AppStore store;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('types');
    Directory('${tmp.path}/types').createSync();
    store = AppStore()
      ..root = tmp
      ..cacheDir = Directory('${tmp.path}/cache');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('Standard-Typ Kultur ist da', () {
    expect(store.types.where((t) => t.id == 'kultur').single.fields.length, 4);
  });

  test('Selbst angelegte „Culture“ verdrängt den Standard-Typ, nichts doppelt', () async {
    await store.addType('Culture', 0xFFFDBA74);
    final names = store.types.map((t) => t.name.toLowerCase()).toList();
    expect(names.where((n) => n == 'culture' || n == 'kultur').length, 1);
    expect(store.type('kultur'), isNull);
  });
}
