import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/store.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory files;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('anhang');
    files = Directory(p.join(root.path, 'entries', 'e1', 'files'));
    await files.create(recursive: true);
  });
  tearDown(() => root.delete(recursive: true));

  List<String> names() => files.listSync().map((f) => p.basename(f.path)).toList()..sort();

  test('Groß/Klein-Doppel, versteckte und .tmp-Namen werden abgleichbar', () async {
    if (Platform.isWindows || Platform.isMacOS) return; // dort gibt es keine Groß/Klein-Doppel
    File(p.join(files.path, 'Bild.png')).writeAsStringSync('a');
    File(p.join(files.path, 'bild.png')).writeAsStringSync('b');
    File(p.join(files.path, '.xyz')).writeAsStringSync('c');
    final tmp = File(p.join(files.path, 'notiz.tmp'))..writeAsStringSync('d');
    final leftover = File(p.join(files.path, 'foto.jpg.tmp'))..writeAsStringSync('e');
    final fresh = File(p.join(files.path, 'neu.jpg.tmp'))..writeAsStringSync('f');
    final old = DateTime.now().subtract(const Duration(days: 2));
    tmp.setLastModifiedSync(old);
    leftover.setLastModifiedSync(old);
    final n = await AppStore.repairAttachmentNames(root);
    expect(n, 4);
    expect(names(), ['Bild.png', '_xyz', 'bild (2).png', 'neu.jpg.tmp', 'notiz_tmp']);
    expect(File(p.join(files.path, 'bild (2).png')).readAsStringSync(), 'b');
    expect(fresh.existsSync(), isTrue);
    // Zweiter Lauf ändert nichts mehr.
    expect(await AppStore.repairAttachmentNames(root), 0);
  });

  test('Zwischendateien und versteckte Dateien sind keine Anhänge', () {
    expect(AppStore.isUnsyncedName('.ordner-id'), isTrue);
    expect(AppStore.isUnsyncedName('bild.jpg.tmp'), isTrue);
    expect(AppStore.isUnsyncedName('bild.jpg'), isFalse);
  });
}
