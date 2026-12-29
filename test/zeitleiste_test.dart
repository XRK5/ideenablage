// Welt-Zeitleiste: gleiche Bedienung wie die anderen Flächen, merkt sich ihren Stand, zeichnet nur Sichtbares (ab v1.26.0).
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/main.dart';
import 'package:ideenablage/notifications.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/ui/entry_page.dart';
import 'package:ideenablage/ui/theme.dart';
import 'package:ideenablage/ui/world_timeline.dart';
import 'package:ideenablage/worldbuilding.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fonts.dart';
import 'generalpruefung_test.dart' show newStore;

late Directory tmp;
late AppStore store;
late String cat;

Future<void> idea(String title, {required String type, required Map<String, String> fields, String? category}) async {
  final e = await store.createEntry(category ?? cat);
  e
    ..title = title
    ..typeId = type;
  fields.forEach(e.setField);
  await store.saveEntry(e);
}

Future<void> page(WidgetTester t, [Size size = const Size(1400, 900)]) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    store: store,
    reminders: Reminders(store),
    child: MaterialApp(theme: buildTheme(Palette.light), home: const Scaffold(body: WorldTimelinePage())),
  ));
  await t.pumpAndSettle();
}

Finder bar(String title) => find.widgetWithText(InkWell, title);

Future<void> wheel(WidgetTester t, Offset at, double dy, {bool shift = false}) async {
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  t.binding.handlePointerEvent(PointerScrollEvent(position: at, scrollDelta: Offset(0, dy), kind: PointerDeviceKind.mouse));
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'de';
    await initializeDateFormatting('de');
    await loadRealFonts();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('zeitleiste');
    store = await newStore(tmp);
    cat = (await store.addCategory('Geschichte', 0xFF67E8F9)).id;
    final w = store.currentWorld
      ..eras = [
        Era(id: 'a', name: 'Alte Zeit', short: 'v. F.', backwards: true),
        Era(id: 'b', name: 'Nach dem Fall', short: 'n. F.'),
      ];
    await store.saveWorld(w);
    await idea('Gründung', type: 'ereignis', fields: {'weltdatum': 'a|900'});
    await idea('Der Fall', type: 'ereignis', fields: {'weltdatum': 'b|0'});
    await idea('Frieden', type: 'ereignis', fields: {'weltdatum': 'b|400'});
    final figuren = (await store.addCategory('Figuren', 0xFFFCD34D)).id;
    await idea('Arin', type: 'figur', fields: {'geburt': 'a|30', 'tod': 'b|45'}, category: figuren);
    await idea('Mira', type: 'figur', fields: {'geburt': 'b|380'}, category: figuren);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('Zeigt erst alles; Mausrad zoomt an der Maus, F zeigt wieder alles', (t) async {
    await page(t);
    for (final s in ['Gründung', 'Der Fall', 'Frieden', 'Arin', 'Mira']) {
      expect(bar(s).hitTestable(), findsOneWidget, reason: s);
      expect(t.getRect(bar(s)).right, lessThanOrEqualTo(1400), reason: s);
    }
    expect(find.text('Alte Zeit'), findsOneWidget);
    final fall = t.getRect(bar('Der Fall'));
    // Mehrmals hinein: was unter der Maus liegt, bleibt dort.
    for (var i = 0; i < 6; i++) {
      await wheel(t, Offset(fall.left + 6, fall.center.dy), -120);
    }
    expect(t.getRect(bar('Der Fall')).left, closeTo(fall.left, .5));
    expect(find.text('Gründung'), findsNothing, reason: 'liegt jetzt weit links außerhalb');
    // Umschalt + Mausrad schiebt.
    await wheel(t, const Offset(700, 500), 100, shift: true);
    expect(t.getRect(bar('Der Fall')).left, closeTo(fall.left - 100, .5));
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.pumpAndSettle();
    expect(t.getRect(bar('Der Fall')), fall);
    final arin = t.getRect(bar('Arin')).width;
    await t.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    await t.pumpAndSettle();
    expect(t.getRect(bar('Arin')).width, greaterThan(arin));
  });

  testWidgets('Ziehen schiebt und öffnet nichts, Klick öffnet die Idee', (t) async {
    await page(t);
    await wheel(t, const Offset(700, 500), -700);
    final at = t.getRect(bar('Der Fall'));
    final g = await t.startGesture(at.center, kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(-1, 0));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(find.byType(EntryPage), findsNothing);
    expect(t.getRect(bar('Der Fall')).left, lessThan(at.left - 3));
    // Über das Ende hinaus lässt sich nichts schieben.
    await t.dragFrom(const Offset(700, 700), const Offset(6000, 0));
    await t.pumpAndSettle();
    expect(bar('Gründung').hitTestable(), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.pumpAndSettle();
    await t.tap(bar('Der Fall'));
    await t.pumpAndSettle();
    expect(find.byType(EntryPage), findsOneWidget);
  });

  testWidgets('Zwei Finger zoomen und schieben', (t) async {
    await page(t, const Size(412, 890));
    final before = t.getRect(bar('Der Fall')).left;
    final far = t.getRect(bar('Frieden')).left - before;
    final a = await t.startGesture(Offset(before - 20, 600), pointer: 1);
    final b = await t.startGesture(Offset(before + 20, 600), pointer: 2);
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-4, 0));
      await b.moveBy(const Offset(4, 0));
    }
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(find.byType(EntryPage), findsNothing);
    expect(t.getRect(bar('Der Fall')).left, closeTo(before, 3));
    expect(bar('Frieden').evaluate().isEmpty || t.getRect(bar('Frieden')).left - t.getRect(bar('Der Fall')).left > far * 2, isTrue);
  });

  testWidgets('Einteilung und Ausschnitt stehen nach dem Zurückkommen wieder da', (t) async {
    await page(t);
    await t.tap(find.text('Nach Typ'));
    await t.pumpAndSettle();
    expect(find.text('Ereignis'), findsOneWidget);
    await wheel(t, t.getRect(bar('Der Fall')).center, -500);
    final there = t.getRect(bar('Der Fall'));
    await t.pumpWidget(const SizedBox());
    await page(t);
    expect(find.text('Ereignis'), findsOneWidget);
    expect(t.getRect(bar('Der Fall')), there);
  });

  testWidgets('Nichts überdeckt sich, bei keiner Zoomstufe', (t) async {
    final r = math.Random(4);
    await t.runAsync(() async {
      for (var i = 0; i < 60; i++) {
        final y = r.nextInt(400);
        await idea('Ereignis Nummer $i ${'x' * r.nextInt(20)}', type: 'ereignis', fields: {'weltdatum': 'b|$y', if (i.isEven) 'bis': 'b|${y + r.nextInt(60)}'});
      }
    });
    await page(t);
    for (var i = 0; i < 14; i++) {
      final rects = [for (final e in find.descendant(of: find.byType(WorldTimelinePage), matching: find.byType(InkWell)).evaluate())
        if (e.findAncestorWidgetOfExactType<Positioned>()?.key != null) t.getRect(find.byElementPredicate((x) => x == e))];
      expect(rects, isNotEmpty);
      for (final (k, a) in rects.indexed) {
        for (final b in rects.skip(k + 1)) {
          expect(a.overlaps(b), isFalse, reason: 'Stufe $i: $a $b');
        }
      }
      await wheel(t, const Offset(700, 500), -90);
    }
  });

  testWidgets('Zeichnet nur, was zu sehen ist', (t) async {
    final r = math.Random(1);
    await t.runAsync(() async {
      for (var i = 0; i < 1000; i++) {
        await idea('Ereignis $i', type: 'ereignis', fields: {'weltdatum': 'b|${r.nextInt(5000)}'});
      }
    });
    await page(t);
    int count() => find.descendant(of: find.byType(WorldTimelinePage), matching: find.byType(Positioned)).evaluate().length;
    final all = count();
    for (var i = 0; i < 60; i++) {
      await wheel(t, const Offset(700, 500), -200);
    }
    expect(all, lessThan(600));
    expect(count(), lessThan(120));
    final watch = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      await wheel(t, const Offset(700, 500), i.isEven ? 100 : -100, shift: true);
    }
    // ignore: avoid_print
    print('alles: $all Elemente, 50 Schritte: ${watch.elapsedMilliseconds} ms');
  });
}
