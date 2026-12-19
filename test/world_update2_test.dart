import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ideenablage/ui/world_timeline.dart';
import 'package:ideenablage/worldbuilding.dart';

void main() {
  group('Weltdatum', () {
    final w = World(id: 'w', name: 'Eldoria', color: 0)
      ..eras = [Era(id: 'a', name: 'Vor dem Fall', short: 'v. F.'), Era(id: 'b', name: 'Nach dem Fall', short: 'n. F.')];

    test('lesen und anzeigen', () {
      final d = WorldDate.parse('b|245')!;
      expect(d.raw, 'b|245');
      expect(d.format(w), '245 n. F.');
      expect(WorldDate.parse('irgendwann'), isNull);
      expect(worldDateText('irgendwann', w), 'irgendwann');
      expect(worldDateText('a|-12', w), '-12 v. F.');
    });

    test('sortiert nach Zeitalter, dann Jahr', () {
      final list = ['b|3', 'a|900', 'b|1', 'x|0'].map((s) => WorldDate.parse(s)!).toList()
        ..sort((p, q) {
          final (a1, b1) = p.key(w);
          final (a2, b2) = q.key(w);
          return a1 != a2 ? a1.compareTo(a2) : b1.compareTo(b2);
        });
      expect(list.map((d) => d.raw), ['a|900', 'b|1', 'b|3', 'x|0']);
    });

    test('Zeitalter bleiben in der Welt erhalten', () {
      final back = World.fromJson(w.toJson())!;
      expect(back.eras.map((e) => e.label), ['v. F.', 'n. F.']);
    });
  });

  test('Karte mit Pins übersteht JSON', () {
    final m = WorldMap(id: 'm', name: 'Kontinent', worldId: 'w', image: 'karte.png', pins: [
      MapPin(id: 'p1', x: .25, y: 1.7, entryId: 'e1'),
      MapPin(id: 'p2', x: .5, y: .5, mapId: 'm2', label: 'Stadt'),
    ])
      ..extra['zukunft'] = 1;
    final back = WorldMap.fromJson(m.toJson())!;
    expect(back.pins.length, 2);
    expect(back.pins.first.y, 1, reason: 'auf das Bild begrenzt');
    expect(back.pins.last.mapId, 'm2');
    expect(back.extra['zukunft'], 1);
  });

  group('Store', () {
    late Directory tmp;
    late AppStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('maps');
      for (final d in ['types', 'maps', 'entries', 'categories', 'worlds']) {
        Directory('${tmp.path}/$d').createSync();
      }
      store = AppStore()
        ..root = tmp
        ..cacheDir = Directory('${tmp.path}/cache')
        ..prefs = prefs;
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('Karte anlegen, Rückverweis, löschen', () async {
      final cat = await store.addCategory('Orte', 0xFF67E8F9);
      final e = await store.createEntry(cat.id);
      final img = File('${tmp.path}/bild.png')..writeAsBytesSync([1, 2, 3]);
      final m = await store.createMap('Kontinent', _File(img));
      expect(File(store.mapImagePath(m)!).existsSync(), isTrue);
      final city = await store.createMap('Stadt', null);
      m.pins.addAll([MapPin(id: 'p', x: .1, y: .2, entryId: e.id), MapPin(id: 'q', x: .3, y: .3, mapId: city.id)]);
      await store.saveMap(m);
      expect(store.mapsOfEntry(e).map((x) => x.name), ['Kontinent']);

      await store.reload();
      expect(store.map(m.id)!.pins.length, 2);

      await store.deleteMap(city);
      expect(store.map(city.id), isNull);
      expect(store.map(m.id)!.pins.last.mapId, isNull, reason: 'Pin zeigt nicht mehr auf gelöschte Karte');
    });

    test('Zeitleiste nimmt Ereignisse und Figuren mit Weltdatum', () async {
      final cat = await store.addCategory('Welt', 0xFF67E8F9);
      final ev = await store.createEntry(cat.id);
      ev
        ..title = 'Der Fall'
        ..typeId = 'ereignis'
        ..setField('weltdatum', 'b|0');
      await store.saveEntry(ev);
      final fig = await store.createEntry(cat.id);
      fig
        ..title = 'Arin'
        ..typeId = 'figur'
        ..setField('geburt', 'a|980')
        ..setField('tod', 'b|40');
      await store.saveEntry(fig);
      final none = await store.createEntry(cat.id);
      none
        ..title = 'Ohne Datum'
        ..typeId = 'figur';
      await store.saveEntry(none);

      final items = timelineItems(store, store.currentWorldId);
      expect(items.map((i) => i.entry.title).toSet(), {'Der Fall', 'Arin'});
      final arin = items.firstWhere((i) => i.entry.title == 'Arin');
      expect(arin.start.raw, 'a|980');
      expect(arin.end!.raw, 'b|40');
    });
  });
}

final class _File extends PlatformFile {
  _File(this.f);
  final File f;
  @override
  String get name => f.uri.pathSegments.last;
  @override
  Uri get uri => f.uri;
  @override
  get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => f.lengthSync();
  @override
  Future<int?> length() async => f.lengthSync();
  @override
  Future<Uint8List> readAsBytes() => f.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() => f.openRead().map(Uint8List.fromList);
}
