import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/map_assets.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/worldbuilding.dart';

void main() {
  test('jedes Symbol, jeder Stempel und jedes Pergament hat eine Datei', () {
    final ids = <String>{};
    for (final g in symbolGroups) {
      for (final s in g.symbols) {
        expect(ids.add(s.id), isTrue, reason: 'doppelt: ${s.id}');
        expect(File(s.asset).existsSync(), isTrue, reason: s.asset);
      }
    }
    expect(ids.length, 247);
    for (final s in mapStamps) {
      expect(File(s.asset).existsSync(), isTrue, reason: s.asset);
      expect(stampGroups, contains(s.group));
    }
    for (final p in parchments) {
      expect(File(p.asset).existsSync(), isTrue, reason: p.asset);
    }
    for (final (a, x, y, size) in sampleStamps) {
      expect(stampById(a), isNotNull, reason: a);
      expect(x >= 0 && x <= 1 && y >= 0 && y <= 1 && size > 0, isTrue);
    }
  });

  test('Stempel und Pin-Symbol bleiben beim Speichern erhalten', () {
    final m = WorldMap(id: 'm', name: 'Karte', pins: [
      MapPin(id: 'p', x: .2, y: .3, symbol: 'castle'),
    ], stamps: [
      MapStamp(id: 's', asset: 'castle', x: .4, y: .5, size: .1),
    ]);
    final back = WorldMap.fromJson(m.toJson())!;
    expect(back.pins.single.symbol, 'castle');
    expect(back.stamps.single.asset, 'castle');
    expect(back.stamps.single.size, closeTo(.1, 1e-9));
    expect(back.extra.containsKey('stamps'), isFalse);
    // Karte ohne Stempel schreibt kein leeres Feld.
    expect(WorldMap(id: 'x', name: 'x').toJson().containsKey('stamps'), isFalse);
  });

  test('Symbol einer Idee', () {
    final e = Entry(id: 'e', categoryId: 'c');
    expect(e.symbol, isNull);
    e.symbol = 'dragon-head';
    expect(e.extra['symbol'], 'dragon-head');
    e.symbol = '';
    expect(e.extra.containsKey('symbol'), isFalse);
    expect(symbolById('gibt-es-nicht'), isNull);
  });
}
