// Landkarten-Editor (ab 1.27.0): Bedienung aller Werkzeuge am PC und am Handy.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/main.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/notifications.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/sync/sync_service.dart';
import 'package:ideenablage/ui/map_editor.dart';
import 'package:ideenablage/ui/map_files.dart';
import 'package:ideenablage/ui/map_stage.dart';
import 'package:ideenablage/ui/theme.dart';
import 'package:ideenablage/ui/world_maps.dart';
import 'package:ideenablage/worldbuilding.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

late Directory tmp;
late AppStore store;

Future<T> io<T>(WidgetTester t, Future<T> Function() f) async => (await t.runAsync(f)) as T;

Future<void> wait(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await io(t, () => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> show(WidgetTester t, {Size size = const Size(1200, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    store: store,
    reminders: Reminders(store),
    child: MaterialApp(theme: buildTheme(Palette.light), home: const Scaffold(body: WorldMapsPage())),
  ));
  await wait(t);
}

/// Dateizugriffe brauchen mehrere Runden: warten, bis [ok] stimmt.
Future<void> until(WidgetTester t, bool Function() ok) async {
  for (var i = 0; i < 100 && !ok(); i++) {
    await io(t, () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue);
}

Future<void> leave(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await until(t, () => store.maps.every((m) => !store.isMapDirty(m.id)));
  await wait(t);
}

MapStageState stage(WidgetTester t) => t.state<MapStageState>(find.byType(MapStage));
MapEditor editor(WidgetTester t) => stage(t).ed;

/// Bildschirmpunkt zu einem Punkt der Karte.
Offset at(WidgetTester t, double x, double y) => t.getTopLeft(find.byType(MapStage)) + stage(t).pan + Offset(x, y) * stage(t).zoom;

Future<WorldMap> newMap(WidgetTester t, {MapKind kind = MapKind.region}) => io(
  t,
  () => store.createMap('Karte', null, setup: (m) {
    m
      ..kind = kind
      ..chosenStyle = MapStyle.parchment
      ..land = LandMask.filled(m.aspect, land: kind != MapKind.world);
  }),
);

Map<String, dynamic> onDisk(WorldMap m) => jsonDecode(File('${tmp.path}/maps/${m.id}.json').readAsStringSync()) as Map<String, dynamic>;

Future<void> drag(WidgetTester t, Offset a, Offset b, {PointerDeviceKind kind = PointerDeviceKind.mouse, int steps = 6}) async {
  final g = await t.startGesture(a, kind: kind);
  for (var i = 1; i <= steps; i++) {
    await g.moveTo(Offset.lerp(a, b, i / steps)!);
    await t.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> click(WidgetTester t, Offset p, {bool twice = false}) async {
  await t.tapAt(p, kind: PointerDeviceKind.mouse);
  if (twice) await t.tapAt(p, kind: PointerDeviceKind.mouse);
  await t.pump(const Duration(milliseconds: 400));
}

/// Pause, damit zwei Klicks kein Doppelklick sind.
Future<void> pause(WidgetTester t) => io(t, () => Future<void>.delayed(const Duration(milliseconds: 380)));

Future<void> keys(WidgetTester t, LogicalKeyboardKey k, {bool ctrl = false, bool shift = false}) async {
  if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyEvent(k);
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pump();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('karten');
    for (final d in AppStore.dataSubfolders) {
      Directory('${tmp.path}/$d').createSync();
    }
    Directory('${tmp.path}/cache').createSync();
    store = AppStore()
      ..root = tmp
      ..cacheDir = Directory('${tmp.path}/cache')
      ..prefs = await SharedPreferences.getInstance();
    store.sync = SyncService(store);
    MapSettings.now
      ..stamp = 'castle'
      ..clip = const [];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('Neue Welt anlegen, Land malen, beim Verlassen gespeichert', (t) async {
    await show(t);
    await t.tap(find.text('Karte anlegen'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Eldoria');
    await t.tap(find.text('Farbig'));
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Karte anlegen').last);
    await until(t, () => find.byType(MapStage).evaluate().isNotEmpty);
    await wait(t);
    final m = store.maps.single;
    expect((m.name, m.kind, m.style), ('Eldoria', MapKind.world, MapStyle.color));
    expect(m.land!.grid.cells.contains(1), isFalse, reason: 'beginnt mit Meer');
    expect(editor(t).tool, MapTool.land);
    await drag(t, at(t, 600, 500), at(t, 900, 700));
    expect(m.land!.grid.cells.where((c) => c == 1).length, greaterThan(500));
    expect(store.isMapDirty(m.id), isTrue);
    await keys(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(m.land!.grid.cells.contains(1), isFalse, reason: 'ein Strich ist ein Schritt');
    await keys(t, LogicalKeyboardKey.keyZ, ctrl: true, shift: true);
    expect(m.land!.grid.cells.contains(1), isTrue);
    await leave(t);
    expect(store.isMapDirty(m.id), isFalse);
    await until(t, () => WorldMap.fromJson(onDisk(m))!.land!.grid.cells.contains(1));
  });

  testWidgets('Schalter aus: Gemaltes wird beim Verlassen verworfen', (t) async {
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Gelände'));
    await t.pump();
    await drag(t, at(t, 600, 500), at(t, 800, 500));
    expect(m.terrain!.layers.keys, [Terrain.forest]);
    expect(m.stamps, isNotEmpty, reason: 'passende Bäume gleich mit');
    await t.tap(find.byType(Switch).first);
    await t.pump();
    await leave(t);
    expect(m.terrain, isNull);
    expect(m.stamps, isEmpty);
    expect(onDisk(m).containsKey('terrain'), isFalse);
  });

  testWidgets('Linie ziehen, Punkt verschieben, löschen, Rückgängig', (t) async {
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Linie'));
    await t.pump();
    await click(t, at(t, 300, 300));
    await click(t, at(t, 500, 400));
    expect(find.text('Fertig'), findsOneWidget);
    await click(t, at(t, 700, 300), twice: true);
    expect(find.text('Fertig'), findsNothing);
    final line = m.lines.single;
    expect((line.kind, line.points.length), (LineKind.river, 3));
    expect((line.points[1] - const Offset(500, 400)).distance, lessThan(2));
    // Frisch gezogen ist sie markiert, ihre Punkte lassen sich verschieben.
    await drag(t, at(t, 500, 400), at(t, 520, 600));
    expect(m.lines.single.points.length, 3);
    expect((m.lines.single.points[1] - const Offset(520, 600)).distance, lessThan(3));
    await t.tap(find.text('Straße'));
    await t.pump();
    expect(m.lines.single.kind, LineKind.road);
    await t.tap(find.text('Löschen'));
    await t.pump();
    expect(m.lines, isEmpty);
    await t.tap(find.byTooltip('Rückgängig (Strg+Z)'));
    await t.pump();
    expect(m.lines.single.kind, LineKind.road);
    await leave(t);
    await until(t, () => (onDisk(m)['lines'] as List?)?.length == 1);
  });

  testWidgets('Stempel setzen, mehrere markieren, kopieren, spiegeln, Reihenfolge, löschen', (t) async {
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Stempel').first);
    await t.pump();
    await click(t, at(t, 400, 400));
    await pause(t);
    await click(t, at(t, 700, 400));
    expect([for (final s in m.stamps) s.asset], ['castle', 'castle']);
    final first = m.stamps.first.id;
    await t.tap(find.text('Auswählen'));
    await t.pump();
    // Rahmen über beide aufziehen, wie im Storyboard mit Umschalt.
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await drag(t, at(t, 250, 250), at(t, 850, 560));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(editor(t).sel.length, 2);
    expect(find.text('2 Stempel markiert'), findsOneWidget);
    await keys(t, LogicalKeyboardKey.keyC, ctrl: true);
    await keys(t, LogicalKeyboardKey.keyV, ctrl: true);
    await t.pump();
    expect(m.stamps.length, 4);
    await t.tap(find.text('Spiegeln'));
    await t.pump();
    expect(m.stamps.where((s) => s.flip).length, 2);
    editor(t).select([first]);
    await t.pump();
    await t.tap(find.text('Vor'));
    await t.pump();
    expect(m.stamps.last.id, first);
    await drag(t, at(t, 400, 400), at(t, 400, 800));
    expect(m.stamps.last.y * m.drawnSize.height, closeTo(800, 6));
    await keys(t, LogicalKeyboardKey.delete);
    expect(m.stamps.length, 3);
    for (var i = 0; i < 12; i++) {
      await keys(t, LogicalKeyboardKey.keyZ, ctrl: true);
    }
    expect(m.stamps, isEmpty);
    await leave(t);
  });

  testWidgets('Gesperrte und ausgeblendete Ebenen bleiben unberührt', (t) async {
    final m = await newMap(t);
    m.stamps.add(MapStamp(id: 's', asset: 'castle', x: .5, y: .5, size: .1));
    await io(t, () => store.saveMap(m));
    await show(t);
    await t.tap(find.byTooltip('Ebene sperren').at(m.layers.order.indexOf(MapLayer.stamps)));
    await t.pump();
    expect(m.layers.locked, {MapLayer.stamps});
    await click(t, at(t, 800, 600));
    expect(editor(t).sel, isEmpty);
    await t.tap(find.text('Stempel').first);
    await t.pump();
    await click(t, at(t, 300, 300));
    expect(m.stamps.length, 1);
    expect(find.text('Die Ebene „Stempel“ ist gesperrt.'), findsOneWidget);
    await leave(t);
  });

  testWidgets('Streuen verteilt viele, entfernt sie wieder', (t) async {
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Streuen'));
    await t.pump();
    await drag(t, at(t, 500, 500), at(t, 900, 500));
    final n = m.stamps.length;
    expect(n, greaterThan(15));
    await t.tap(find.text('Stempel entfernen'));
    await t.pump();
    await drag(t, at(t, 500, 500), at(t, 900, 500));
    expect(m.stamps.length, lessThan(n ~/ 2));
    MapSettings.now.scatterErase = false;
    await leave(t);
  });

  testWidgets('Reich zeichnen und mit einer Idee verknüpfen', (t) async {
    late Entry e;
    await io(t, () async {
      final c = await store.addCategory('Orte', 0xFF67E8F9);
      e = await store.createEntry(c.id);
      e.title = 'Aldermark';
      await store.saveEntry(e);
    });
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Reich'));
    await t.pump();
    await click(t, at(t, 300, 300));
    await click(t, at(t, 700, 300));
    await click(t, at(t, 700, 700));
    await t.tap(find.text('Fertig'));
    await t.pump();
    expect(m.realms.single.points.length, 3);
    await t.tap(find.text('Idee verknüpfen …'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aldermark'));
    await t.pumpAndSettle();
    expect(m.realms.single.entryId, e.id);
    expect(store.mapsOfEntry(e), [m]);
    expect(find.text('Aldermark'), findsWidgets);
    await leave(t);
    await until(t, () => WorldMap.fromJson(onDisk(m))!.realms.firstOrNull?.entryId == e.id);
  });

  testWidgets('Schrift: tippen, schreiben, leere verschwindet', (t) async {
    final m = await newMap(t);
    await show(t);
    await t.tap(find.text('Schrift').first);
    await t.pump();
    await click(t, at(t, 600, 400));
    await t.pump();
    await t.enterText(find.byType(TextField), 'Goldsand');
    await t.pump();
    expect(m.texts.single.text, 'Goldsand');
    await t.tap(find.text('Meer'));
    await t.pump();
    expect((m.texts.single.kind, m.texts.single.bend), (TextKind.sea, 30));
    await pause(t);
    await click(t, at(t, 1200, 900));
    expect(m.texts.length, 2);
    await t.tap(find.text('Auswählen'));
    await t.pump();
    expect(m.texts.length, 1, reason: 'nichts geschrieben');
    await leave(t);
  });

  testWidgets('Pin: neuer Ort über das Fenster, Detailkarte über die Einstellungen', (t) async {
    final m = await newMap(t);
    final city = await io(t, () => store.createMap('Stadt', null));
    await show(t);
    await t.tap(find.text('Pin').first);
    await t.pump();
    await click(t, at(t, 600, 400));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Thalor');
    await t.pump();
    await t.tap(find.text('Neuen Ort erstellen').last);
    await until(t, () => m.pins.isNotEmpty);
    final e = store.entry(m.pins.single.entryId!)!;
    expect((e.title, e.typeId), ('Thalor', 'ort'));
    editor(t).select(const []);
    await t.pump();
    await t.tap(find.text('Detailkarte verknüpfen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(SimpleDialogOption, 'Stadt'));
    await t.pumpAndSettle();
    await click(t, at(t, 1000, 700));
    await t.pump();
    expect(m.pins.last.mapId, city.id);
    await leave(t);
  });

  testWidgets('Handy: ein Finger malt, zwei Finger zoomen, Blätter öffnen', (t) async {
    final m = await newMap(t, kind: MapKind.world);
    await show(t, size: const Size(412, 800));
    await t.tap(find.byTooltip('Werkzeug: Auswählen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Land'));
    await t.pumpAndSettle();
    expect(editor(t).tool, MapTool.land);
    editor(t).set.land = true;
    final a = await t.startGesture(at(t, 500, 500), pointer: 1);
    final b = await t.startGesture(at(t, 900, 500), pointer: 2);
    await b.moveBy(const Offset(40, 0));
    await t.pump();
    await b.up();
    await a.up();
    await t.pump();
    expect(m.land!.grid.cells.contains(1), isFalse);
    expect(editor(t).canUndo, isFalse);
    await drag(t, at(t, 500, 500), at(t, 900, 500), kind: PointerDeviceKind.touch);
    expect(m.land!.grid.cells.contains(1), isTrue);
    await t.tap(find.byTooltip('Einstellungen'));
    await t.pumpAndSettle();
    expect(find.text('Land malen'), findsOneWidget);
    await t.tap(find.byTooltip('Schließen'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Ebenen'));
    await t.pumpAndSettle();
    expect(find.text('Flüsse und Wege'), findsOneWidget);
    await leave(t);
  });

  testWidgets('Export: PNG in voller Größe, eigenes Bild als Stempel', (t) async {
    final m = await newMap(t);
    m.stamps.add(MapStamp(id: 's', asset: 'castle', x: .5, y: .5, size: .1));
    await show(t);
    final ed = editor(t);
    final (w, h) = await io(t, () async {
      final img = await renderMap(ed, side: 800);
      return (img.width, img.height);
    });
    expect((w, h), (800, 600));
    final asset = await io(t, () => importStamp(ed, 'Bild.jpg', File('assets/parchment/parchmentAncient.jpg').readAsBytesSync()));
    final name = asset.substring(MapStamp.ownPrefix.length);
    expect(File('${tmp.path}/maps/${m.id}/$name').existsSync(), isTrue);
    // Nicht benutzt: beim Verlassen wieder weg.
    await leave(t);
    expect(File('${tmp.path}/maps/${m.id}/$name').existsSync(), isFalse);
  });

  test('PDF enthält alle Pixel', () {
    final rgba = Uint8List.fromList([for (var i = 0; i < 6 * 4; i++) ...[i * 9, 255 - i, i * 3, 255]]);
    final pdf = mapPdf(rgba, 6, 4), s = latin1.decode(pdf);
    expect(s, startsWith('%PDF-1.5'));
    final from = pdf.length - int.parse(RegExp(r'startxref\n(\d+)').firstMatch(s)!.group(1)!);
    expect(s.substring(s.length - from), startsWith('xref'));
    final head = s.lastIndexOf('stream\n', s.indexOf('endstream', s.indexOf('/Image'))) + 7;
    final len = int.parse(RegExp(r'/Length (\d+) >>\nstream\n').allMatches(s).last.group(1)!);
    final rows = zlib.decode(pdf.sublist(head, head + len));
    expect(rows.length, (6 * 3 + 1) * 4);
    var r = 0;
    for (var x = 0; x < 6; x++) {
      r = (r + rows[1 + x * 3]) & 255;
      expect(r, rgba[x * 4]);
    }
  });

  test('Neuer Rahmen: Linien und Schrift behalten ihren Platz', () {
    final m = WorldMap(id: 'm', name: 'm')
      ..lines = [MapLine(id: 'l', kind: LineKind.road, points: const [Offset(10, 100), Offset(20, 200)])]
      ..texts = [MapText(id: 't', text: 'x', x: 5, y: 300)];
    stretchContent(m, .5);
    expect(m.lines.single.points, const [Offset(10, 50), Offset(20, 100)]);
    expect(m.texts.single.y, 150);
  });
}
