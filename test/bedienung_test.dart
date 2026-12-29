// Bewegen in der App: ein Zurück für alles, Verlauf zwischen Ideen, Schnellsuche, Tasten, Stand merken (ab v1.26.0).
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/main.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/notifications.dart';
import 'package:ideenablage/search.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/storyboard_model.dart';
import 'package:ideenablage/ui/entry_card.dart';
import 'package:ideenablage/ui/entry_page.dart';
import 'package:ideenablage/ui/lexicon.dart';
import 'package:ideenablage/ui/settings_page.dart';
import 'package:ideenablage/ui/shell.dart';
import 'package:ideenablage/ui/storyboard.dart';
import 'package:ideenablage/ui/theme.dart';
import 'package:ideenablage/worldbuilding.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fonts.dart';
import 'generalpruefung_test.dart' show newStore;

late Directory tmp;
late AppStore store;
late IdeaCategory figuren, orte;
late Entry mira, turm, drache;

const pc = Size(1400, 900), handy = Size(412, 890);

Future<void> app(WidgetTester t, [Size size = pc]) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    store: store,
    reminders: Reminders(store),
    child: MaterialApp(theme: buildTheme(Palette.light), home: const Shell()),
  ));
  await t.pumpAndSettle();
}

Future<void> keys(WidgetTester t, LogicalKeyboardKey k, {bool ctrl = false, bool alt = false}) async {
  if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await t.sendKeyEvent(k);
  if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

/// Klick mit einer Maustaste, z. B. der Zurück-Taste am Daumen.
Future<void> mouse(WidgetTester t, int button) async {
  final g = await t.startGesture(const Offset(900, 500), kind: PointerDeviceKind.mouse, buttons: button);
  await g.up();
  await t.pumpAndSettle();
}

Finder card(Entry e) => find.widgetWithText(EntryCard, e.title);
Future<void> tapText(WidgetTester t, String s) async {
  await t.tap(find.text(s).first);
  await t.pumpAndSettle();
}

/// Verknüpfte Idee in der offenen Idee antippen.
Future<void> tapLink(WidgetTester t, String s) async {
  final link = find.descendant(of: find.byType(ListTile), matching: find.text(s)).first;
  await t.ensureVisible(link);
  await t.pumpAndSettle();
  await t.tap(link);
  await t.pumpAndSettle();
}

/// Antippen, danach echte Dateizugriffe abwarten (die laufen in Widget-Tests sonst nicht).
Future<void> tapIo(WidgetTester t, Finder f) async {
  await t.tap(f);
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  }
  await t.pumpAndSettle();
}

/// Titel der gezeigten Idee.
String? shownIdea() {
  final page = find.byType(EntryPage).evaluate();
  return page.isEmpty ? null : store.entry((page.last.widget as EntryPage).entryId)!.title;
}

Section section(WidgetTester t) => (t.state(find.byType(Shell)) as dynamic).section as Section;

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'de';
    await initializeDateFormatting('de');
    await loadRealFonts();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('bedienung');
    store = await newStore(tmp);
    figuren = await store.addCategory('Figuren', 0xFF67E8F9);
    orte = await store.addCategory('Orte', 0xFFFCD34D);
    Future<Entry> idea(String title, String text, IdeaCategory c, [String? type]) async {
      final e = await store.createEntry(c.id);
      e
        ..title = title
        ..text = text
        ..typeId = type;
      await store.saveEntry(e);
      return e;
    }

    mira = await idea('Mira', 'Diebin aus der Unterstadt', figuren, 'figur');
    turm = await idea('Alter Turm', 'Ruine am Fluss', orte, 'ort');
    drache = await idea('Drache', 'Schläft unter dem Berg', figuren);
    await store.addLink(mira, turm);
    await store.addLink(turm, drache);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('Zurück', () {
    testWidgets('Bereiche, Kategorien und Storyboards sind Schritte, Vorwärts geht auch', (t) async {
      final b = (await t.runAsync(() => store.createBoard('Akt 1', BoardTemplate.empty)))!;
      await app(t);
      await tapText(t, 'Figuren');
      expect(card(turm), findsNothing);
      await tapText(t, 'Kalender');
      await tapText(t, 'Lexikon');
      expect(section(t), Section.lexicon);
      await keys(t, LogicalKeyboardKey.arrowLeft, alt: true);
      expect(section(t), Section.calendar);
      await mouse(t, kBackMouseButton);
      expect(section(t), Section.board);
      expect(card(turm), findsNothing, reason: 'wieder in der Kategorie');
      await keys(t, LogicalKeyboardKey.escape);
      expect(card(turm), findsOneWidget, reason: 'alle Ideen');
      await mouse(t, kForwardMouseButton);
      expect(card(turm), findsNothing);
      await keys(t, LogicalKeyboardKey.arrowRight, alt: true);
      expect(section(t), Section.calendar);

      storyboardRequest.value = b.id;
      await t.pumpAndSettle();
      expect(section(t), Section.storyboard);
      await keys(t, LogicalKeyboardKey.escape);
      expect(section(t), Section.storyboard, reason: 'Esc verlässt das Board nicht');
      await keys(t, LogicalKeyboardKey.arrowLeft, alt: true);
      expect(section(t), Section.calendar);
    });

    testWidgets('Ganz oben passiert am PC nichts', (t) async {
      await app(t);
      await keys(t, LogicalKeyboardKey.escape);
      await mouse(t, kBackMouseButton);
      expect(section(t), Section.board);
      expect(find.text('Nochmal zurück zum Beenden'), findsNothing);
    });

    testWidgets('Von Idee zu Idee: Zurück führt zur vorigen, X schließt alles', (t) async {
      await app(t);
      await tapText(t, 'Mira');
      expect(find.text('Zurück: Pinnwand'), findsOneWidget);
      expect(find.byTooltip('Schließen'), findsNothing);
      await tapLink(t, 'Alter Turm');
      expect((shownIdea(), find.byType(EntryPage).evaluate().length), ('Alter Turm', 1));
      expect(find.text('Zurück: Mira'), findsOneWidget);
      await tapLink(t, 'Drache');
      expect(shownIdea(), 'Drache');
      await keys(t, LogicalKeyboardKey.escape);
      expect(shownIdea(), 'Alter Turm');
      await t.tap(find.byTooltip('Vorwärts (Alt+→)'));
      await t.pumpAndSettle();
      expect(shownIdea(), 'Drache');
      await t.tap(find.byTooltip('Schließen'));
      await t.pumpAndSettle();
      expect(shownIdea(), isNull);
      expect(section(t), Section.board);
    });

    testWidgets('Esc im Textfeld verlässt erst das Feld', (t) async {
      await app(t);
      await tapText(t, 'Mira');
      await t.tap(find.widgetWithText(TextField, 'Mira'));
      await t.pump();
      await keys(t, LogicalKeyboardKey.escape);
      expect(shownIdea(), 'Mira');
      await keys(t, LogicalKeyboardKey.escape);
      expect(shownIdea(), isNull);
    });

    testWidgets('Neue Idee: gleich nach dem Tippen zurück verliert nichts', (t) async {
      await app(t);
      final vorher = store.entries.length;
      await tapIo(t, find.widgetWithText(FilledButton, 'Neue Idee'));
      await t.enterText(find.widgetWithText(TextField, 'Titel'), 'Blitzidee');
      await t.pump(const Duration(milliseconds: 50));
      await tapIo(t, find.byType(BackButton));
      expect(store.entries.length, vorher + 1);
      expect(card(store.entries.firstWhere((e) => e.title == 'Blitzidee')), findsOneWidget);
    });

    testWidgets('Welt wechseln: Zurück führt in die alte Welt', (t) async {
      final w = World(id: 'w2', name: 'Eisreich', color: 0xFF67E8F9);
      await t.runAsync(() => store.saveWorld(w));
      await app(t);
      await tapText(t, 'Kalender');
      await tapText(t, 'Pinnwand');
      await tapText(t, 'Eisreich');
      expect(store.currentWorldId, 'w2');
      await mouse(t, kBackMouseButton);
      expect(store.currentWorldId, defaultWorldId);
      expect(card(mira), findsOneWidget);
    });
  });

  group('Handy', () {
    testWidgets('Lexikon steht unten, Einstellungen als Zahnrad oben', (t) async {
      await app(t, handy);
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Lexikon')));
      await t.pumpAndSettle();
      expect(find.byType(LexiconPage), findsOneWidget);
      await t.tap(find.byTooltip('Einstellungen'));
      await t.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 3);
      await t.tap(find.byTooltip('Zurück'));
      await t.pumpAndSettle();
      expect(find.byType(LexiconPage), findsOneWidget);
      // Zurück-Taste
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(section(t), Section.board);
    });

    testWidgets('Alle Bereiche passen auf ein kleines Handy', (t) async {
      await t.runAsync(() => store.createBoard('Akt 1', BoardTemplate.empty));
      await app(t, handy);
      for (final s in ['Kalender', 'Storyboard', 'Lexikon', 'Erledigt', 'Pinnwand']) {
        await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(s)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: s);
      }
    });
  });

  group('Schnellsuche', () {
    test('findet auch Felder im Steckbrief und Verweise', () async {
      mira.setField('rolle', 'Hauptfigur');
      expect(store.searchText(mira), contains('Diebin'));
      final f = store.type('figur')!.fields;
      final frei = f.firstWhere((x) => x.kind == FieldKind.text || x.kind == FieldKind.longText);
      mira.setField(frei.id, 'Meisterdiebin');
      final verweis = f.where((x) => x.kind == FieldKind.ref).firstOrNull;
      if (verweis != null) mira.setField(verweis.id, [drache.id]);
      expect(searchEverything(store, 'meisterdiebin').map((h) => h.entry), [mira]);
      if (verweis != null) expect(store.searchText(mira), contains('Drache'));
      expect(store.filter.apply(store.entries, query: 'meisterdiebin', textOf: store.searchText), [mira]);
      expect(matchesQuery('Der alte Turm', 'turm alt'), isTrue);
    });

    test('Titel zuerst, dann Text; Boards, Kategorien und Termine sind dabei', () async {
      await store.createBoard('Turmbau', BoardTemplate.empty);
      await store.saveEvent(CalEvent(id: 'e', title: 'Turmspringen', start: DateTime(2026, 12, 1), repeat: Repeat(freq: RepeatFreq.weekly)));
      final h = searchEverything(store, 'turm', now: DateTime(2026, 12, 29));
      expect(h.map((x) => x.title), ['Turmbau', 'Turmspringen', 'Alter Turm']);
      expect(h[1].day, DateTime(2026, 12, 29));
      expect(searchEverything(store, 'orte').first.kind, HitKind.category);
      expect(searchEverything(store, '').first.entry, isNotNull);
    });

    testWidgets('Strg+K, tippen, Pfeil, Eingabe öffnet die Idee', (t) async {
      await app(t);
      await keys(t, LogicalKeyboardKey.keyK, ctrl: true);
      expect(find.text('Zuletzt bearbeitet'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Überall suchen …'), 'dra');
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(shownIdea(), 'Drache');
      // In einer offenen Idee geht es in deren Verlauf weiter.
      await keys(t, LogicalKeyboardKey.keyK, ctrl: true);
      await t.enterText(find.widgetWithText(TextField, 'Überall suchen …'), 'mira');
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect((shownIdea(), find.byType(EntryPage).evaluate().length), ('Mira', 1));
      await keys(t, LogicalKeyboardKey.keyK, ctrl: true);
      await t.enterText(find.widgetWithText(TextField, 'Überall suchen …'), 'orte');
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.go);
      await t.pumpAndSettle();
      expect(shownIdea(), isNull);
      expect((card(turm).evaluate().length, card(mira).evaluate().length), (1, 0));
    });

    testWidgets('Strg+1 bis 5, Strg+F und Strg+N', (t) async {
      await app(t);
      await keys(t, LogicalKeyboardKey.digit4, ctrl: true);
      expect(section(t), Section.lexicon);
      await keys(t, LogicalKeyboardKey.keyF, ctrl: true);
      expect(t.widget<TextField>(find.widgetWithText(TextField, 'Im Lexikon suchen')).focusNode!.hasFocus, isTrue);
      await keys(t, LogicalKeyboardKey.digit1, ctrl: true);
      await keys(t, LogicalKeyboardKey.keyF, ctrl: true);
      expect(t.widget<TextField>(find.widgetWithText(TextField, 'Ideen durchsuchen…')).focusNode!.hasFocus, isTrue);
      final n = store.entries.length;
      await t.runAsync(() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyN);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pumpAndSettle();
      expect(store.entries.length, n + 1);
      expect(find.byType(EntryPage), findsOneWidget);
    });
  });

  group('Pinnwand', () {
    testWidgets('Suche und Typ bleiben beim Wechseln stehen, Zurück leert die Suche', (t) async {
      await app(t);
      await t.enterText(find.widgetWithText(TextField, 'Ideen durchsuchen…'), 'ruine');
      await t.pumpAndSettle();
      expect(card(mira), findsNothing);
      await tapText(t, 'Kalender');
      await keys(t, LogicalKeyboardKey.arrowLeft, alt: true);
      expect((card(turm).evaluate().length, card(mira).evaluate().length), (1, 0));
      await keys(t, LogicalKeyboardKey.escape);
      expect(card(mira), findsOneWidget);
    });

    testWidgets('Rechtsklick öffnet das Menü, mehrere Ideen auf einmal ändern', (t) async {
      await app(t);
      await t.tap(card(mira), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(find.text('Kategorie ändern …'), findsOneWidget);
      await tapText(t, 'Auswählen');
      expect(find.text('1 ausgewählt'), findsOneWidget);
      await t.tap(card(drache));
      await t.pumpAndSettle();
      expect(find.text('2 ausgewählt'), findsOneWidget);
      expect(shownIdea(), isNull);
      await t.tap(find.byTooltip('Kategorie ändern …'));
      await t.pumpAndSettle();
      await tapIo(t, find.descendant(of: find.byType(SimpleDialog), matching: find.text('Orte')));
      expect((mira.categoryId, drache.categoryId), (orte.id, orte.id));
      await tapIo(t, find.byTooltip('Anheften'));
      expect((mira.pinned, drache.pinned, turm.pinned), (true, true, false));
      await keys(t, LogicalKeyboardKey.escape);
      expect(find.textContaining('ausgewählt'), findsNothing);
    });

    testWidgets('Karten ohne Bild sind kompakt und zeigen nur ganze Zeilen', (t) async {
      turm
        ..title = 'Ein ziemlich langer Titel, der auf der Karte über zwei Zeilen geht'
        ..text = 'Zeile um Zeile ' * 40
        ..tags = ['ruine', 'fluss'];
      await t.runAsync(() => store.saveEntry(turm));
      for (final size in [pc, handy]) {
        await app(t, size);
        expect(t.takeException(), isNull);
        expect(t.getSize(card(turm)).height, EntryRows.compact);
        final text = find.textContaining('Zeile um Zeile');
        final lines = t.widget<Text>(text).maxLines!;
        expect(lines, greaterThan(0));
        expect(lines * 13 * 1.4, lessThanOrEqualTo(t.getSize(text).height), reason: '$size');
        await t.pumpWidget(const SizedBox());
      }
    });
  });

  group('Storyboard', () {
    late Board board;
    setUp(() async {
      board = await store.createBoard('Akt 1', BoardTemplate.empty);
      board.cards.add(BoardCard(id: 'k', kind: CardKind.idea, entryId: mira.id, x: 0, y: 0));
      store.touchBoard(board);
      await store.commitBoards();
    });

    testWidgets('Leiste passt am PC in eine Zeile, Seltenes steht unter „Mehr“', (t) async {
      for (final size in [pc, const Size(1920, 1080)]) {
        await app(t, size);
        await tapText(t, 'Storyboard');
        expect(t.getCenter(find.byTooltip('Mehr')).dy, closeTo(t.getCenter(find.text('Notiz')).dy, 4), reason: '$size');
        await t.tap(find.byTooltip('Mehr'));
        await t.pumpAndSettle();
        for (final s in ['Abschnitt', 'Umranden', 'Angleichen', 'Abzweig', 'Rückkehr-Punkt']) {
          expect(find.text(s), findsOneWidget, reason: s);
        }
        await tapText(t, 'Abschnitt');
        expect(board.groups, isNotEmpty);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 4)); // Sicherheitskopie
      }
    });

    testWidgets('Mehrere Ideen auf einmal aufs Board, auch eine ganze Kategorie', (t) async {
      await app(t);
      await tapText(t, 'Storyboard');
      await t.tap(find.text('Idee'));
      await t.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      Finder row(String s) => find.descendant(of: dialog, matching: find.widgetWithText(ListTile, s));
      expect(row('Mira'), findsNothing, reason: 'liegt schon auf dem Board');
      await t.tap(find.descendant(of: row('Orte'), matching: find.byType(Checkbox)));
      await t.pumpAndSettle();
      expect(find.text('1 Idee aufs Board'), findsOneWidget);
      await t.tap(row('Drache')); // solange etwas angehakt ist, hakt ein Tipp an
      await t.pumpAndSettle();
      await tapText(t, '2 Ideen aufs Board');
      expect(board.cards.map((c) => c.entryId).toSet(), {mira.id, turm.id, drache.id});
      final rects = [for (final c in board.cards) c.rect];
      for (final (i, a) in rects.indexed) {
        expect(rects.skip(i + 1).any(a.overlaps), isFalse);
      }
      // Die neuen sind markiert, das Seitenfeld lässt sich mit X schließen.
      expect(find.text('2 Karten markiert'), findsOneWidget);
      await t.tap(find.byTooltip('Schließen'));
      await t.pumpAndSettle();
      expect(find.text('2 Karten markiert'), findsNothing);
      await t.pump(const Duration(seconds: 4)); // Sicherheitskopie
    });

    testWidgets('Eine einzelne Idee geht mit einem Tipp; Suche findet auch Tags', (t) async {
      turm.tags = ['ruine'];
      await app(t);
      await tapText(t, 'Storyboard');
      await t.sendKeyEvent(LogicalKeyboardKey.keyI);
      await t.pumpAndSettle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'ruine');
      await t.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Drache'), findsNothing);
      await t.tap(find.widgetWithText(ListTile, 'Alter Turm'));
      await t.pumpAndSettle();
      expect(board.cards.last.entryId, turm.id);
      await t.pump(const Duration(seconds: 4)); // Sicherheitskopie
    });

    testWidgets('Seitenfeld hat am PC ein X', (t) async {
      await app(t);
      await tapText(t, 'Storyboard');
      await t.tapAt(t.getCenter(find.text('Mira').last), buttons: kSecondaryMouseButton);
      await t.pumpAndSettle();
      await tapText(t, 'Bearbeiten');
      expect(find.text('Idee bearbeiten'), findsOneWidget);
      await t.tap(find.byTooltip('Schließen'));
      await t.pumpAndSettle();
      expect(find.text('Idee bearbeiten'), findsNothing);
    });
  });
}
