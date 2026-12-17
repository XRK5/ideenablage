import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/store.dart';
import 'package:ideenablage/sync/sync_engine.dart';

import 'sync_test.dart' show FakeRemote, entry;

/// Datenordner fehlt oder ist ausgetauscht: Der Abgleich darf dann nichts in Dropbox löschen.
void main() {
  late Directory tmp;
  late FakeRemote remote;

  SyncEngine device(String name, {String? folder, bool legacy = false, bool downloadOnly = false}) => SyncEngine(
        root: Directory('${tmp.path}/$name/data'),
        stateFile: File('${tmp.path}/$name/state.json'),
        remote: remote,
        folderId: folder,
        adoptLegacyFolder: legacy,
        downloadOnly: downloadOnly,
      );
  File f(String dev, String rel) => File('${tmp.path}/$dev/data/$rel');
  void write(String dev, String rel, String c) => (f(dev, rel)..createSync(recursive: true)).writeAsStringSync(c);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ordner');
    remote = FakeRemote();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void fillPc() {
    write('pc', 'format.json', '{"format":3}');
    write('pc', 'categories/default-worldbuilding.json', '{"id":"default-worldbuilding"}');
    for (var i = 0; i < 5; i++) {
      write('pc', 'entries/e$i/entry.json', entry('Idee $i', DateTime(2026, 12, 1)));
    }
    write('pc', 'boards/b1.json', '{"id":"b1","cards":[]}');
  }

  /// Datenordner weg, App legt beim Start format.json und eine Standardkategorie an.
  void wipePc() {
    Directory('${tmp.path}/pc/data').deleteSync(recursive: true);
    write('pc', 'format.json', '{"format":3}');
    write('pc', 'categories/default-worldbuilding.json', '{"id":"default-worldbuilding"}');
  }

  test('Neuer Ordner (neue Kennung): nichts in Dropbox gelöscht, alles zurückgeholt', () async {
    fillPc();
    await device('pc', folder: 'A').run();
    expect(remote.files.length, 8);
    wipePc();
    final r = await device('pc', folder: 'B').run();
    expect(r.deletedRemote, 0);
    expect(remote.files.length, 8);
    expect(f('pc', 'entries/e3/entry.json').existsSync(), isTrue);
    expect(f('pc', 'boards/b1.json').existsSync(), isTrue);
  });

  test('Gleicher Ordner: Löschen wird weiter übertragen', () async {
    fillPc();
    await device('pc', folder: 'A').run();
    f('pc', 'entries/e1/entry.json').deleteSync();
    final r = await device('pc', folder: 'A').run();
    expect(r.deletedRemote, 1);
    expect(remote.get('/entries/e1/entry.json'), isNull);
  });

  test('Ältere Version ohne Kennung: Ordner mit Daten wird übernommen (Löschen geht weiter)', () async {
    fillPc();
    await device('pc').run(); // alte Version: keine Kennung im Stand
    f('pc', 'entries/e1/entry.json').deleteSync();
    final r = await device('pc', folder: 'A', legacy: true).run();
    expect(r.deletedRemote, 1);
  });

  test('Ältere Version ohne Kennung, Ordner war leer: nichts löschen', () async {
    fillPc();
    await device('pc').run();
    wipePc();
    final r = await device('pc', folder: 'A', legacy: false).run();
    expect(r.deletedRemote, 0);
    expect(remote.files.length, 8);
  });

  group('Nur herunterladen (Mini-Kalender)', () {
    test('holt Neues und Geändertes, ändert Dropbox nie', () async {
      fillPc();
      await device('pc', folder: 'A').run();
      await device('mini', folder: 'M').run();
      // Anderes Gerät ändert e1, löscht e2, legt e9 an.
      remote.put('/entries/e1/entry.json', entry('neu', DateTime(2026, 12, 5)));
      remote.files.remove('/entries/e2/entry.json');
      remote.put('/entries/e9/entry.json', entry('Idee 9', DateTime(2026, 12, 5)));
      // Hier lokal: e3 geändert, e4 gelöscht, e8 neu.
      write('mini', 'entries/e3/entry.json', entry('lokal', DateTime(2026, 12, 6)));
      f('mini', 'entries/e4/entry.json').deleteSync();
      write('mini', 'entries/e8/entry.json', entry('lokal neu', DateTime(2026, 12, 6)));
      final before = {for (final e in remote.files.entries) e.key: e.value.$1};

      final r = await device('mini', folder: 'M', downloadOnly: true).run();
      expect(r.uploaded + r.deletedRemote, 0);
      expect({for (final e in remote.files.entries) e.key: e.value.$1}, before);
      expect(f('mini', 'entries/e1/entry.json').readAsStringSync(), contains('neu'));
      expect(f('mini', 'entries/e2/entry.json').existsSync(), isFalse);
      expect(f('mini', 'entries/e9/entry.json').existsSync(), isTrue);
      expect(f('mini', 'entries/e3/entry.json').readAsStringSync(), contains('lokal'));
      expect(f('mini', 'entries/e8/entry.json').existsSync(), isTrue);

      // Danach gleicht die große App (gleicher Stand) normal ab: Lokales geht hoch, e4 wird gelöscht.
      final r2 = await device('mini', folder: 'M').run();
      expect(r2.deletedRemote, 1);
      expect(remote.get('/entries/e4/entry.json'), isNull);
      expect(remote.get('/entries/e3/entry.json'), contains('lokal'));
      expect(remote.get('/entries/e8/entry.json'), isNotNull);
      expect(remote.get('/entries/e1/entry.json'), contains('neu'));
    });
  });

  group('Datenordner', () {
    test('hasData erkennt leere und gefüllte Ordner', () async {
      final d = Directory('${tmp.path}/x');
      expect(await AppStore.hasData(d), isFalse);
      Directory('${d.path}/entries').createSync(recursive: true);
      Directory('${d.path}/categories').createSync(recursive: true);
      expect(await AppStore.hasData(d), isFalse);
      File('${d.path}/categories/c.json').writeAsStringSync('{}');
      expect(await AppStore.hasData(d), isTrue);
    });

    test('Name des Datenordners ist fest', () {
      expect(AppStore.dataFolderName, 'Ideenablage');
    });

    test('Dateinamen für die Ablage', () {
      expect(AppStore.safeAttachmentName('.versteckt.txt'), '_versteckt.txt');
      expect(AppStore.safeAttachmentName('notiz.TMP'), 'notiz_tmp');
      expect(AppStore.safeAttachmentName('a/b:c.png'), 'a_b_c.png');
      expect(AppStore.safeAttachmentName('Bild.png'), 'Bild.png');
    });

    test('Kennungen aus fremden Dateien', () {
      expect(AppStore.isSafeId('default-worldbuilding'), isTrue);
      expect(AppStore.isSafeId('3f2a1c4e-1b2c-4d5e-8f90-123456789abc'), isTrue);
      expect(AppStore.isSafeId('../boards/x'), isFalse);
      expect(AppStore.isSafeId('..'), isFalse);
      expect(AppStore.isSafeId(''), isFalse);
    });
  });
}
