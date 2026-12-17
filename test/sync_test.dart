import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/sync/sync_engine.dart';

class FakeRemote implements Remote {
  final files = <String, (List<int>, DateTime)>{}; // Pfad mit '/'

  @override
  Future<List<RemoteFile>> listAll() async =>
      [for (final e in files.entries) RemoteFile(e.key, dropboxContentHash(e.value.$1), e.value.$2)];

  final failing = <String>{};
  int downloads = 0;

  /// Ab diesem Download antwortet „Dropbox“ nicht mehr (null: nie).
  int? timeoutAfter;
  void _maybeTimeout() {
    if (timeoutAfter != null && downloads > timeoutAfter!) throw TimeoutException('Dropbox antwortet nicht');
  }

  @override
  Future<List<int>> download(String path) async {
    downloads++;
    return files[path]!.$1;
  }

  @override
  Future<void> downloadTo(String path, File target) async {
    downloads++;
    _maybeTimeout();
    await target.writeAsBytes(files[path]!.$1);
  }

  @override
  Future<String> upload(String path, File file) async {
    if (failing.contains(path)) throw Exception('Datei zu groß');
    final bytes = await file.readAsBytes();
    files[path] = (bytes, DateTime.now());
    return dropboxContentHash(bytes);
  }

  @override
  Future<void> delete(String path) async => files.remove(path);

  void put(String path, String content) => files[path] = (utf8.encode(content), DateTime.now());
  String? get(String path) => files[path] == null ? null : utf8.decode(files[path]!.$1);
}

String entry(String title, DateTime updated) =>
    jsonEncode({'id': 'e1', 'title': title, 'updatedAt': updated.toUtc().toIso8601String()});

void main() {
  late Directory tmp;
  late FakeRemote remote;

  SyncEngine device(String name) => SyncEngine(
        root: Directory('${tmp.path}/$name/data'),
        stateFile: File('${tmp.path}/$name/state.json'),
        remote: remote,
      );
  File f(String dev, String rel) => File('${tmp.path}/$dev/data/$rel');
  void write(String dev, String rel, String c) => (f(dev, rel)..createSync(recursive: true)).writeAsStringSync(c);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sync');
    remote = FakeRemote();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('PC lädt hoch, Handy lädt herunter', () async {
    write('pc', 'entries/e1/entry.json', entry('Velmora', DateTime(2026, 12, 1)));
    write('pc', 'entries/e1/files/Wappen Ä.png', 'bild');
    final r1 = await device('pc').run();
    expect(r1.uploaded, 2);
    expect(remote.get('/entries/e1/files/Wappen Ä.png'), 'bild');

    final r2 = await device('handy').run();
    expect(r2.downloaded, 2);
    expect(f('handy', 'entries/e1/files/Wappen Ä.png').readAsStringSync(), 'bild');

    final r3 = await device('handy').run();
    expect(r3.nothingChanged, isTrue);
  });

  test('Abbruch mitten im Abgleich: schon Heruntergeladenes steht im Ergebnis, nächster Lauf meldet es nicht neu', () async {
    // So kam auf dem Linux-PC „Alles aktuell“, obwohl Kategorie und Board fehlten: Die Dateien waren
    // schon geholt, die App hatte sie wegen des Abbruchs nur nicht neu eingelesen.
    write('pc', 'categories/c1.json', '{"id":"c1","name":"Neu"}');
    write('pc', 'boards/b1.json', '{"id":"b1","name":"Board"}');
    write('pc', 'entries/e1/files/gross.bin', 'x');
    await device('pc').run();

    remote.timeoutAfter = 2;
    final linux = device('linux');
    await expectLater(linux.run(), throwsA(isA<TimeoutException>()));
    expect(linux.result.downloaded, 2);

    remote.timeoutAfter = null;
    final again = await device('linux').run();
    expect(again.downloaded, 1); // nur noch die fehlende Datei
  });

  test('Änderung auf einer Seite wird übertragen', () async {
    write('pc', 'categories/c1.json', '{"name":"A"}');
    await device('pc').run();
    await device('handy').run();

    write('handy', 'categories/c1.json', '{"name":"B"}');
    expect((await device('handy').run()).uploaded, 1);
    expect((await device('pc').run()).downloaded, 1);
    expect(f('pc', 'categories/c1.json').readAsStringSync(), '{"name":"B"}');
  });

  test('Konflikt: neueres updatedAt gewinnt', () async {
    write('pc', 'entries/e1/entry.json', entry('Start', DateTime(2026, 12, 1)));
    await device('pc').run();
    await device('handy').run();

    write('pc', 'entries/e1/entry.json', entry('Vom PC', DateTime(2026, 12, 3)));
    write('handy', 'entries/e1/entry.json', entry('Vom Handy', DateTime(2026, 12, 2)));
    await device('handy').run(); // Handy lädt zuerst hoch
    final r = await device('pc').run(); // PC hat beide geändert, PC ist neuer
    expect(r.conflicts, 1);
    expect(remote.get('/entries/e1/entry.json'), contains('Vom PC'));
    await device('handy').run();
    expect(f('handy', 'entries/e1/entry.json').readAsStringSync(), contains('Vom PC'));
  });

  test('Löschen wird in beide Richtungen übertragen', () async {
    write('pc', 'entries/e1/files/a.pdf', 'a');
    write('pc', 'entries/e1/files/b.pdf', 'b');
    await device('pc').run();
    await device('handy').run();

    f('pc', 'entries/e1/files/a.pdf').deleteSync();
    expect((await device('pc').run()).deletedRemote, 1);
    expect(remote.files.containsKey('/entries/e1/files/a.pdf'), isFalse);
    expect((await device('handy').run()).deletedLocal, 1);
    expect(f('handy', 'entries/e1/files/a.pdf').existsSync(), isFalse);
    expect(f('handy', 'entries/e1/files/b.pdf').existsSync(), isTrue);
  });

  test('Leere Dropbox löscht keine lokalen Daten', () async {
    write('pc', 'entries/e1/entry.json', entry('X', DateTime(2026)));
    await device('pc').run();
    remote.files.clear();
    final r = await device('pc').run();
    expect(r.deletedLocal, 0);
    expect(r.uploaded, 1);
    expect(f('pc', 'entries/e1/entry.json').existsSync(), isTrue);
  });

  test('Eine Problemdatei hält den Rest des Abgleichs nicht auf', () async {
    write('pc', 'entries/e1/files/riesig.mp4', 'video');
    write('pc', 'entries/e1/entry.json', entry('X', DateTime(2026)));
    remote.failing.add('/entries/e1/files/riesig.mp4');
    final r = await device('pc').run();
    expect(r.uploaded, 1);
    expect(r.failed.single, contains('riesig.mp4'));
    expect(remote.get('/entries/e1/entry.json'), contains('X'));
    remote.failing.clear();
    final r2 = await device('pc').run();
    expect(r2.uploaded, 1);
    expect(r2.failed, isEmpty);
  });

  test('Konflikt: Dropbox-Fassung wird nur einmal geladen', () async {
    write('pc', 'entries/e1/entry.json', entry('Start', DateTime(2026, 12, 1)));
    await device('pc').run();
    await device('handy').run();
    write('pc', 'entries/e1/entry.json', entry('PC alt', DateTime(2026, 12, 2)));
    write('handy', 'entries/e1/entry.json', entry('Handy neu', DateTime(2026, 12, 3)));
    await device('handy').run();
    remote.downloads = 0;
    await device('pc').run();
    expect(remote.downloads, 1);
    expect(f('pc', 'entries/e1/entry.json').readAsStringSync(), contains('Handy neu'));
  });
}
