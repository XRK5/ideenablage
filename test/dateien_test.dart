// Dateien und Bilder aus anderen Programmen: aufs Fenster ziehen und mit Strg+V einfügen (ab v1.26.0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/desktop.dart';
import 'package:ideenablage/main.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/notifications.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/storyboard_model.dart';
import 'package:ideenablage/ui/entry_card.dart';
import 'package:ideenablage/ui/entry_page.dart';
import 'package:ideenablage/ui/shell.dart';
import 'package:ideenablage/ui/storyboard.dart';
import 'package:ideenablage/ui/theme.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fonts.dart';
import 'generalpruefung_test.dart' show newStore;

/// 1×1 Pixel, rot.
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

/// Dasselbe als Windows-Bild (24 Bit, eine Zeile mit Füllbyte).
final bmp = Uint8List.fromList([
  ...ascii.encode('BM'), 58, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0, //
  40, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 24, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, //
  0, 0, 255, 0,
]);

late Directory tmp;
late AppStore store;
late IdeaCategory orte;
late Entry burg;

/// Was gerade in der Zwischenablage liegt.
List<String> clipFiles = [];
Map<String, Object>? clipImage;
String? clipText;

String file(String name, [String text = 'x']) => (File('${tmp.path}/$name')..writeAsStringSync(text)).path;

/// Echte Dateizugriffe abwarten (die laufen in Widget-Tests sonst nicht).
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  }
  await t.pumpAndSettle();
}

/// Meldung der Fensterhülle an die App.
Future<Object?> window(WidgetTester t, String method, [Object? args]) async {
  const codec = StandardMethodCodec();
  ByteData? answer;
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    Desktop.channel.name,
    codec.encodeMethodCall(MethodCall(method, args)),
    (data) => answer = data,
  );
  if (method != 'drop') await t.pump();
  return answer == null ? null : codec.decodeEnvelope(answer!);
}

Future<bool> over(WidgetTester t, Offset at) async => await window(t, 'dragOver', [at.dx, at.dy]) == true;

/// Wie die Fensterhülle: erst „weg“, dann abgelegt.
Future<void> drop(WidgetTester t, Offset at, List<String> files) async {
  await window(t, 'dragLeave');
  // Die Antwort kommt erst, wenn die Dateien kopiert sind.
  unawaited(window(t, 'drop', {'x': at.dx, 'y': at.dy, 'files': files}));
  await settle(t);
}

Future<void> paste(WidgetTester t) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(LogicalKeyboardKey.keyV);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settle(t);
}

Future<void> app(WidgetTester t) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    Desktop.channel,
    (call) async => switch (call.method) {
      'clipboardFiles' => clipFiles,
      'clipboardImage' => clipImage,
      _ => null,
    },
  );
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') return clipText == null ? null : {'text': clipText};
    if (call.method == 'Clipboard.hasStrings') return {'value': clipText != null};
    if (call.method == 'Clipboard.setData') clipText = (call.arguments as Map)['text'] as String?;
    return null;
  });
  await t.pumpWidget(
    AppScope(
      store: store,
      reminders: Reminders(store),
      child: MaterialApp(theme: buildTheme(Palette.light), home: const Shell()),
    ),
  );
  await t.pumpAndSettle();
}

Finder card(Entry e) => find.widgetWithText(EntryCard, e.title);

Future<void> openBurg(WidgetTester t) async {
  await t.tap(card(burg));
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
    tmp = Directory.systemTemp.createTempSync('dateien');
    clipFiles = [];
    clipImage = null;
    clipText = null;
    store = await newStore(tmp);
    orte = await store.addCategory('Orte', 0xFFFCD34D);
    burg = await store.createEntry(orte.id);
    burg
      ..title = 'Burg'
      ..text = 'Am Fluss';
    await store.saveEntry(burg);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('Ziehen', () {
    testWidgets('Auf die offene Idee: Dateien kommen in die Dateiablage, Ordner nicht', (t) async {
      await app(t);
      await openBurg(t);
      expect(await over(t, const Offset(700, 400)), isTrue);
      expect(find.text('Zu dieser Idee hinzufügen'), findsOneWidget);
      final ordner = Directory('${tmp.path}/Bilder')..createSync();
      await drop(t, const Offset(700, 400), [file('plan.txt'), ordner.path, file('Mauer.txt')]);
      expect(find.text('Zu dieser Idee hinzufügen'), findsNothing);
      expect(burg.files, ['Mauer.txt', 'plan.txt']);
      expect(File(store.filePath(burg, 'plan.txt')).existsSync(), isTrue);
      expect(find.text('2 Dateien hinzugefügt. Ordner werden nicht übernommen.'), findsOneWidget);
    });

    testWidgets('Der Hinweis verschwindet beim Verlassen und spätestens bei der nächsten Mausbewegung', (t) async {
      await app(t);
      await openBurg(t);
      await over(t, const Offset(700, 400));
      await window(t, 'dragLeave');
      expect(find.text('Zu dieser Idee hinzufügen'), findsNothing);
      await over(t, const Offset(700, 400));
      expect(find.text('Zu dieser Idee hinzufügen'), findsOneWidget);
      final m = await t.createGesture(kind: PointerDeviceKind.mouse);
      await m.addPointer(location: const Offset(10, 10));
      await m.moveTo(const Offset(500, 400));
      await t.pump();
      expect(find.text('Zu dieser Idee hinzufügen'), findsNothing);
      await m.removePointer();
    });

    testWidgets('Pinnwand: auf eine Karte zu dieser Idee, daneben eine neue', (t) async {
      await app(t);
      await over(t, t.getCenter(card(burg)));
      expect(find.text('Neue Idee anlegen'), findsNothing);
      await drop(t, t.getCenter(card(burg)), [file('plan.txt')]);
      expect(burg.files, ['plan.txt']);
      expect(find.byType(EntryPage), findsNothing);

      const daneben = Offset(1200, 800);
      expect(await over(t, daneben), isTrue);
      expect(find.text('Neue Idee anlegen'), findsOneWidget);
      await drop(t, daneben, [file('skizze.txt')]);
      final neu = store.entries.singleWhere((e) => e.id != burg.id);
      expect(neu.files, ['skizze.txt']);
      expect((t.widget(find.byType(EntryPage)) as EntryPage).entryId, neu.id);
    });

    testWidgets('Wo nichts abgelegt werden kann, sagt die App nein', (t) async {
      await app(t);
      expect(await over(t, const Offset(60, 700)), isFalse, reason: 'Seitenleiste');
      await t.tap(find.byTooltip('Sortieren und Filtern'));
      await t.pumpAndSettle();
      expect(await over(t, const Offset(1200, 800)), isFalse, reason: 'ein Fenster liegt darüber');
    });

    testWidgets('Storyboard: auf eine Karte zu dieser Idee, auf freie Fläche eine neue an der Stelle', (t) async {
      final b = (await t.runAsync(() async {
        final b = await store.createBoard('Akt 1', BoardTemplate.empty);
        b.cards.add(BoardCard(id: 'k1', kind: CardKind.idea, entryId: burg.id, x: 0, y: 0));
        await store.saveBoard(b);
        return b;
      }))!;
      await app(t);
      storyboardRequest.value = b.id;
      await t.pumpAndSettle();
      final onCard = t.getCenter(find.text('Burg'));
      expect(await over(t, onCard), isTrue);
      expect(find.text('Zu „Burg“ hinzufügen'), findsOneWidget);
      await drop(t, onCard, [file('plan.txt')]);
      expect(burg.files, ['plan.txt']);

      final frei = onCard + const Offset(0, 250);
      await over(t, frei);
      expect(find.text('Neue Idee anlegen'), findsOneWidget);
      await drop(t, frei, [file('turm.txt')]);
      expect(b.cards.length, 2);
      final neu = store.entry(b.cards.last.entryId!)!;
      expect(neu.files, ['turm.txt']);
      expect(b.cards.last.rect.center.dy, greaterThan(100));
      await t.pump(const Duration(seconds: 4));
    });
  });

  group('Strg+V', () {
    testWidgets('Im Text: Dateien und Bilder in die Ablage, Text wie gewohnt', (t) async {
      await app(t);
      await openBurg(t);
      final text = find.widgetWithText(TextField, 'Am Fluss');
      await t.tap(text);
      await t.pump();
      t.widget<TextField>(text).controller!.selection = const TextSelection.collapsed(offset: 8);

      clipFiles = [file('plan.txt')];
      clipText = 'plan.txt';
      await paste(t);
      expect(burg.files, ['plan.txt']);
      expect(find.text('Am Fluss'), findsOneWidget);

      clipFiles = [];
      clipText = 'https://example.org/burg.png'; // Browser legen die Adresse neben das kopierte Bild.
      clipImage = {'name': '.png', 'data': png};
      await paste(t);
      expect(burg.files, hasLength(2));
      expect(burg.files.first, matches(RegExp(r'^Bild \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d\.png$')));
      expect(find.text('Am Fluss'), findsOneWidget);

      clipText = ' und Wald';
      await paste(t);
      expect(find.text('Am Fluss und Wald'), findsOneWidget, reason: 'Text geht vor Bild');
      clipImage = null;
      clipText = ' https://example.org';
      await paste(t);
      expect(find.text('Am Fluss und Wald https://example.org'), findsOneWidget);
      expect(burg.files, hasLength(2));
      await t.pump(const Duration(seconds: 1));
      await settle(t);
    });

    testWidgets('Ohne Textfeld: in die offene Idee, auf der Pinnwand eine neue Idee', (t) async {
      await app(t);
      clipImage = {'name': '.bmp', 'data': bmp};
      await paste(t);
      final neu = store.entries.singleWhere((e) => e.id != burg.id);
      expect(neu.files.single, endsWith('.png'), reason: 'Windows-Bild wird umgewandelt');
      expect(File(store.filePath(neu, neu.files.single)).readAsBytesSync().sublist(1, 4), ascii.encode('PNG'));
      await t.tap(find.byType(BackButton));
      await settle(t);
      expect(store.entries.length, 2, reason: 'mit Datei ist die Idee nicht leer');

      await openBurg(t);
      await paste(t);
      expect(burg.files, hasLength(1));
    });

    testWidgets('Pinnwand: im Suchfeld bleibt es beim Einfügen von Text', (t) async {
      await app(t);
      await t.tap(find.byType(TextField));
      await t.pump();
      clipImage = {'name': '.png', 'data': png};
      await paste(t);
      expect(store.entries, [burg]);
      clipText = 'Bur';
      await paste(t);
      expect(find.widgetWithText(TextField, 'Bur'), findsOneWidget);
    });
  });

  group('Dateiablage', () {
    test('Nicht lesbare Dateien werden genannt, die übrigen kommen an', () async {
      expect(await store.addFilePaths(burg, [file('a.txt'), '${tmp.path}/weg.txt', file('b.txt')]), ['weg.txt']);
      expect(burg.files, ['a.txt', 'b.txt']);
      expect(Directory('${tmp.path}/entries/${burg.id}/files').listSync(), hasLength(2));
    });

    test('Gleicher Name zweimal zur selben Zeit: beide bleiben', () async {
      final a = file('plan.txt', 'eins');
      final dir = Directory('${tmp.path}/x')..createSync();
      final b = (File('${dir.path}/plan.txt')..writeAsStringSync('zwei')).path;
      await Future.wait([store.addFilePaths(burg, [a]), store.addFilePaths(burg, [b])]);
      expect(burg.files, ['plan (2).txt', 'plan.txt']);
      expect(File(store.filePath(burg, 'plan.txt')).readAsStringSync(), 'eins');
      expect(File(store.filePath(burg, 'plan (2).txt')).readAsStringSync(), 'zwei');
    });
  });
}
