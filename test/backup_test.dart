import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/app_info.dart';
import 'package:ideenablage/backup.dart';
import 'package:ideenablage/export.dart';
import 'package:ideenablage/models.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;

Future<void> _write(String root, String rel, String content) async {
  final f = File(p.join(root, rel));
  await f.parent.create(recursive: true);
  await f.writeAsString(content);
}

Future<Map<String, String>> _snapshot(String root) async {
  final out = <String, String>{};
  await for (final f in Directory(root).list(recursive: true)) {
    if (f is File) out[p.relative(f.path, from: root)] = await f.readAsString();
  }
  return out;
}

void main() {
  late Directory tmp;
  late String root;

  setUpAll(() => initializeDateFormatting('de'));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('backup_test');
    root = p.join(tmp.path, 'Ideenablage');
    await _write(root, 'categories/c1.json', jsonEncode({'id': 'c1', 'name': 'Welt'}));
    await _write(root, 'entries/e1/entry.json', jsonEncode({'id': 'e1', 'title': 'Drache'}));
    await _write(root, 'entries/e1/files/bild.png', 'PNGDATA');
    await _write(root, 'entries/e2/entry.json', jsonEncode({'id': 'e2', 'deleted': true}));
    await _write(root, 'boards/b1.json', '{"id":"b1"}');
    await _write(root, 'entries/e1/entry.json.tmp', 'halb');
  });

  tearDown(() => tmp.delete(recursive: true));

  test('Backup und Zurückspielen ergeben wieder denselben Stand', () async {
    final zip = p.join(tmp.path, 'b.zip');
    final before = await _snapshot(root)
      ..remove(p.join('entries', 'e1', 'entry.json.tmp'));
    final info = await createBackup(root, zip);
    expect(info.ideas, 1); // e2 ist gelöscht
    expect(info.files, 1);
    expect((await readBackupInfo(zip)).appVersion, appVersion);

    // Danach geht etwas kaputt bzw. kommt dazu.
    await _write(root, 'entries/e1/entry.json', '{"id":"e1","title":"falsch"}');
    await _write(root, 'entries/e3/entry.json', '{"id":"e3"}');

    await restoreBackup(root, zip);
    final after = await _snapshot(root);
    expect(after, before);
    expect(await Directory('$root.alt').exists(), isFalse);
    expect(await Directory('$root.wiederherstellen').exists(), isFalse);
    // Fehlende Grundordner werden angelegt.
    expect(await Directory(p.join(root, 'events')).exists(), isTrue);
  });

  test('Fremde ZIP-Dateien werden abgelehnt und nichts geändert', () async {
    final zip = p.join(tmp.path, 'fremd.zip');
    final enc = ZipFileEncoder()..create(zip);
    enc.addArchiveFile(ArchiveFile.string('irgendwas.txt', 'hallo'));
    await enc.close();
    final before = await _snapshot(root);
    await expectLater(restoreBackup(root, zip), throwsA(isA<BackupException>()));
    expect(await _snapshot(root), before);
  });

  test('Backup einer neueren Formatversion wird abgelehnt', () async {
    final zip = p.join(tmp.path, 'neu.zip');
    final enc = ZipFileEncoder()..create(zip);
    enc.addArchiveFile(ArchiveFile.string(backupManifestName,
        jsonEncode({'createdAt': DateTime.now().toIso8601String(), 'appVersion': '9.0.0', 'format': dataFormat + 1})));
    await enc.close();
    await expectLater(restoreBackup(root, zip), throwsA(isA<BackupException>()));
  });

  test('Pfade, die aus dem Ordner herausführen, werden nicht entpackt', () async {
    final zip = p.join(tmp.path, 'boese.zip');
    final enc = ZipFileEncoder()..create(zip);
    enc.addArchiveFile(ArchiveFile.string(backupManifestName,
        jsonEncode({'createdAt': DateTime.now().toIso8601String(), 'appVersion': '1.10.0', 'format': 1})));
    enc.addArchiveFile(ArchiveFile.string('../draussen.txt', 'x'));
    enc.addArchiveFile(ArchiveFile.string('entries/a/entry.json', '{"id":"a"}'));
    await enc.close();
    await restoreBackup(root, zip);
    expect(await File(p.join(tmp.path, 'draussen.txt')).exists(), isFalse);
    expect(await File(p.join(root, 'entries', 'a', 'entry.json')).exists(), isTrue);
  });

  test('Automatische Backups: nur die letzten 3 bleiben', () async {
    final dir = Directory(p.join(tmp.path, 'auto'));
    await dir.create();
    for (var i = 1; i <= 5; i++) {
      await File(p.join(dir.path, 'auto-2026120$i-120000.zip')).writeAsString('alt');
    }
    final auto = AutoBackups(dir);
    await auto.create(root, 'Test');
    final names = dir.listSync().map((f) => p.basename(f.path)).toList()..sort();
    expect(names.length, 3);
    expect(names, isNot(contains('auto-20261201-120000.zip')));
    final list = await auto.list();
    expect(list.first.reason, 'Test');
  });

  test('Formatnummer: ohne Datei 1, sonst der gespeicherte Wert', () async {
    expect(await readDataFormat(root), 1);
    await _write(root, 'format.json', '{"format": 2}');
    expect(await readDataFormat(root), 2);
  });

  test('Markdown-Export einer Idee', () {
    final e = Entry(id: 'e1', categoryId: 'c', title: 'Drache', text: 'Feuer speiend', createdAt: DateTime(2026, 12, 1),
        tags: ['welt'], links: ['e2'])
      ..files = ['bild 1.png'];
    final md = entryToMarkdown(e, categoryName: 'Worldbuilding', linkTitles: {'e2': 'Burg'});
    expect(md, startsWith('# Drache\n'));
    expect(md, contains('Kategorie: Worldbuilding · Angelegt: 1.12.2026'));
    expect(md, contains('Tags: #welt'));
    expect(md, contains('Feuer speiend'));
    expect(md, contains('- Burg'));
    expect(md, contains('[bild 1.png](bild%201.png)'));
  });

  test('Dateinamen und doppelte Ordner', () {
    expect(safeFileName('a/b: c?'), 'a b c');
    expect(safeFileName('   '), 'Ohne Titel');
    expect(uniqueNames(['A', 'a', 'B', 'A']), ['A', 'a (2)', 'B', 'A (3)']);
  });

  test('Termine als .ics', () {
    final ics = eventsToIcs([
      CalEvent(id: 't1', title: 'Geburtstag, Oma', start: DateTime(2026, 12, 24), reminderMinutes: 60),
      CalEvent(id: 't2', title: 'Arzt', start: DateTime(2026, 12, 3, 14, 30), allDay: false, reminderMinutes: 15),
      CalEvent(id: 't3', title: 'weg', start: DateTime(2026, 1, 1), deleted: true),
    ], now: DateTime.utc(2026, 12, 11));
    expect(ics, contains('BEGIN:VCALENDAR'));
    expect(ics, contains('DTSTART;VALUE=DATE:20261224'));
    expect(ics, contains('DTEND;VALUE=DATE:20261225'));
    expect(ics, contains('SUMMARY:Geburtstag\\, Oma'));
    expect(ics, contains('TRIGGER:PT480M'));
    expect(ics, contains('TRIGGER:-PT15M'));
    expect(ics, isNot(contains('weg')));
    expect(ics.split('\r\n').every((l) => utf8.encode(l).length <= 75), isTrue);
  });

  test('Lange Zeilen werden umgebrochen', () {
    final ics = eventsToIcs([CalEvent(id: 'x', title: 'Ä' * 100, start: DateTime(2026, 1, 1))]);
    expect(ics.split('\r\n').every((l) => utf8.encode(l).length <= 75), isTrue);
    final unfolded = ics.replaceAll('\r\n ', '');
    expect(unfolded, contains('SUMMARY:${'Ä' * 100}'));
  });

  test('Markdown-ZIP enthält Text und Anhänge', () async {
    final zip = p.join(tmp.path, 'export.zip');
    await writeMarkdownZip(zip, [
      ExportItem('Welt/Drache', '# Drache', {'bild.png': p.join(root, 'entries/e1/files/bild.png')}),
    ]);
    final names = ZipDecoder().decodeBytes(await File(zip).readAsBytes()).map((f) => f.name).toList();
    expect(names, containsAll(['Welt/Drache/Drache.md', 'Welt/Drache/bild.png']));
  });

  test('appVersion passt zu pubspec.yaml', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    final v = RegExp(r'^version: (\S+?)\+', multiLine: true).firstMatch(pub)!.group(1);
    expect(v, appVersion);
  });
}
