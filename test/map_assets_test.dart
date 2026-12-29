import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/map_assets.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/ui/map_art.dart';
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
    StampLibrary.use(File('assets/map_art/stamps.txt').readAsStringSync());
    for (final s in mapStamps) {
      expect(StampLibrary.loaded![s.id], isNotNull, reason: s.id);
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

  test('Drehung, Ausrichten und Kachelzahl bleiben erhalten', () {
    final m = WorldMap(id: 'm', name: 'K', stamps: [MapStamp(id: 's', asset: 'castle', x: .5, y: .5, rot: 3, snap: true)]);
    m.gridCols = 40;
    final back = WorldMap.fromJson(m.toJson())!;
    expect(back.stamps.single.rot, 3);
    expect(back.stamps.single.snap, isTrue);
    expect(back.gridCols, 40);
    // Standardwerte schreiben nichts.
    final plain = MapStamp(id: 'p', asset: 'castle', x: 0, y: 0).toJson();
    expect(plain.containsKey('rot'), isFalse);
    expect(plain.containsKey('snap'), isFalse);
    m.gridCols = 20;
    expect(m.toJson().containsKey('gridCols'), isFalse);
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
