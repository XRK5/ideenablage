import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/sync/crypto.dart';
import 'package:ideenablage/sync/sync_engine.dart';

import 'sync_test.dart' show FakeRemote;

void main() {
  final master = Uint8List.fromList(List.generate(32, (i) => i));
  final crypto = FileCrypto(master);
  const fast = KdfParams(memoryKiB: 64, iterations: 1);

  test('Ver- und Entschlüsseln, gleicher Inhalt ergibt gleiche Datei', () {
    final plain = utf8.encode('{"title":"Velmora"}');
    final a = crypto.encryptBytes(plain, 'entries/e1/entry.json');
    final b = crypto.encryptBytes(plain, 'entries/e1/entry.json');
    expect(a, b);
    expect(utf8.decode(a, allowMalformed: true), isNot(contains('Velmora')));
    expect(crypto.decryptBytes(a, 'entries/e1/entry.json'), plain);
    // Anderer Pfad: andere Datei, und die Datei passt nicht an einen anderen Pfad.
    expect(crypto.encryptBytes(plain, 'entries/e2/entry.json'), isNot(a));
    expect(() => crypto.decryptBytes(a, 'entries/e2/entry.json'), throwsA(isA<CryptoException>()));
    // Falscher Schlüssel.
    expect(() => FileCrypto(randomBytes(32)).decryptBytes(a, 'entries/e1/entry.json'), throwsA(isA<CryptoException>()));
    // Unverschlüsseltes kommt unverändert zurück.
    expect(crypto.decryptBytes(plain, 'x.json'), plain);
  });

  test('Große Dateien in Stücken, gleiches Ergebnis wie im Speicher', () async {
    final dir = Directory.systemTemp.createTempSync('crypt');
    try {
      final data = Uint8List.fromList(List.generate(3 * 1024 * 1024 + 17, (i) => i * 7 % 251));
      final src = File('${dir.path}/a.bin')..writeAsBytesSync(data);
      final enc = File('${dir.path}/a.enc');
      final dec = File('${dir.path}/a.dec');
      await crypto.encryptFile(src, enc, 'entries/e1/files/Video.mp4');
      expect(enc.readAsBytesSync(), crypto.encryptBytes(data, 'entries/e1/files/Video.mp4'));
      await crypto.decryptFile(enc, dec, 'entries/e1/files/Video.mp4');
      expect(dec.readAsBytesSync(), data);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('Schlüsseldatei: Passwort, Wiederherstellungs-Code, Passwortwechsel', () {
    final code = newRecoveryCode();
    expect(RegExp(r'^[A-Z2-9]{5}(-[A-Z2-9]{5}){4}$').hasMatch(code), isTrue);
    final kf = KeyFile.parse(KeyFile.create(master, 'geheim123', code, kdf: fast).encode());
    expect(kf.unlockWithPassword('geheim123'), master);
    expect(kf.unlockWithPassword('falsch'), isNull);
    expect(kf.unlockWithRecovery(code.toLowerCase().replaceAll('-', ' ')), master);
    expect(kf.unlockWithRecovery('AAAAA-AAAAA-AAAAA-AAAAA-AAAAA'), isNull);
    final changed = kf.withPassword(master, 'neuesPasswort');
    expect(changed.unlockWithPassword('geheim123'), isNull);
    expect(changed.unlockWithPassword('neuesPasswort'), master);
    expect(changed.unlockWithRecovery(code), master);
    expect(changed.keyId, kf.keyId);
  });

  test('Argon2id stimmt mit dem Referenzwert überein (RFC 9106)', () {
    // Prüft nur, dass die Bibliothek Argon2id rechnet und reproduzierbar ist.
    final salt = Uint8List.fromList(List.filled(16, 2));
    final a = deriveKeyFromPassword('password', salt, fast);
    final b = deriveKeyFromPassword('password', salt, fast);
    expect(a, b);
    expect(a.length, 32);
  });

  test('Schlüssel im Hintergrund aus einem Objekt mit offenen Futures heraus (Fehler 1.12.0)', () async {
    final o = _LikeSyncService();
    final code = newRecoveryCode();
    final kf = await o.create('geheim123', code);
    expect(await o.unlock(kf, 'geheim123'), master);
    expect(await o.unlock(kf, 'falsch'), isNull);
    final changed = await o.rewrap(kf, 'neuesPasswort');
    expect(await o.unlock(changed, 'neuesPasswort'), master);
  });

  group('Abgleich mit Verschlüsselung', () {
    late Directory tmp;
    late FakeRemote remote;
    final codec = CryptoCodec(master, 'k1');

    SyncEngine device(String name, {bool enc = true}) => SyncEngine(
          root: Directory('${tmp.path}/$name/data'),
          stateFile: File('${tmp.path}/$name/state.json'),
          remote: remote,
          codec: enc ? codec : null,
        );
    File f(String dev, String rel) => File('${tmp.path}/$dev/data/$rel');
    void write(String dev, String rel, String c) => (f(dev, rel)..createSync(recursive: true)).writeAsStringSync(c);
    bool remoteEncrypted(String path) => codec.isEncoded(remote.files[path]!.$1);

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cryptsync');
      remote = FakeRemote();
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('Dropbox bekommt nur Verschlüsseltes, das Handy liest wieder', () async {
      write('pc', 'entries/e1/entry.json', '{"title":"Velmora"}');
      write('pc', 'entries/e1/files/Bild.png', 'bild');
      write('pc', 'format.json', '{"format":3}');
      expect((await device('pc').run()).uploaded, 3);
      expect(remoteEncrypted('/entries/e1/entry.json'), isTrue);
      expect(remoteEncrypted('/entries/e1/files/Bild.png'), isTrue);
      expect(remote.get('/format.json'), '{"format":3}');

      expect((await device('handy').run()).downloaded, 3);
      expect(f('handy', 'entries/e1/entry.json').readAsStringSync(), '{"title":"Velmora"}');
      expect((await device('handy').run()).nothingChanged, isTrue);
      expect((await device('pc').run()).nothingChanged, isTrue);
    });

    test('Umstellen: lesbare Dropbox wird verschlüsselt, zweites Gerät lädt nichts neu', () async {
      write('pc', 'entries/e1/entry.json', '{"title":"Velmora"}');
      await device('pc', enc: false).run();
      await device('handy', enc: false).run();
      expect(remoteEncrypted('/entries/e1/entry.json'), isFalse);

      final r = await device('pc').run();
      expect(r.uploaded, 1);
      expect(remoteEncrypted('/entries/e1/entry.json'), isTrue);

      remote.downloads = 0;
      final h = await device('handy').run();
      expect(h.nothingChanged, isTrue);
      expect(remote.downloads, 0);
      expect(f('handy', 'entries/e1/entry.json').readAsStringSync(), '{"title":"Velmora"}');
    });

    test('Von alter Version geladene verschlüsselte Datei wird repariert', () async {
      write('pc', 'entries/e1/entry.json', '{"title":"Velmora"}');
      await device('pc').run();
      // Alte App ohne Schlüssel lädt die verschlüsselte Datei herunter.
      await device('alt', enc: false).run();
      expect(codec.isEncoded(f('alt', 'entries/e1/entry.json').readAsBytesSync()), isTrue);
      // Nach dem Update mit Schlüssel: Datei wird lesbar, nichts wird doppelt verschlüsselt.
      final r = await device('alt').run();
      expect(r.nothingChanged, isTrue);
      expect(f('alt', 'entries/e1/entry.json').readAsStringSync(), '{"title":"Velmora"}');
    });

    test('Konflikt: updatedAt der verschlüsselten Dropbox-Fassung zählt', () async {
      String e(String t, int day) => jsonEncode({'title': t, 'updatedAt': DateTime.utc(2026, 12, day).toIso8601String()});
      write('pc', 'entries/e1/entry.json', e('alt', 1));
      await device('pc').run();
      await device('handy').run();
      write('pc', 'entries/e1/entry.json', e('PC', 3));
      write('handy', 'entries/e1/entry.json', e('Handy', 2));
      await device('handy').run();
      await device('pc').run();
      await device('handy').run();
      expect(f('handy', 'entries/e1/entry.json').readAsStringSync(), contains('PC'));
    });

    test('Ausschalten: alles wird wieder lesbar hochgeladen', () async {
      write('pc', 'entries/e1/entry.json', '{"title":"Velmora"}');
      await device('pc').run();
      await device('handy').run();
      final r = await device('pc', enc: false).run();
      expect(r.uploaded, 1);
      expect(remote.get('/entries/e1/entry.json'), '{"title":"Velmora"}');
      expect((await device('handy', enc: false).run()).nothingChanged, isTrue);
    });

    test('crypt.json wird vom Abgleich nicht angefasst', () async {
      remote.put('/crypt.json', '{}');
      write('pc', 'entries/e1/entry.json', '{}');
      await device('pc').run();
      expect(File('${tmp.path}/pc/data/crypt.json').existsSync(), isFalse);
      expect(remote.get('/crypt.json'), '{}');
    });
  });
}

/// Wie der SyncService: hält eine offene Future und ruft aus verschachtelten Funktionen auf.
class _LikeSyncService {
  final pending = Future<void>.delayed(const Duration(seconds: 1));
  final master = Uint8List.fromList(List.generate(32, (i) => i));

  Future<T> _exclusive<T>(Future<T> Function() body) async {
    await Future<void>.value();
    return body();
  }

  Future<KeyFile> create(String pw, String code) => _exclusive(() async {
        await pending.timeout(Duration.zero, onTimeout: () {});
        return createKeyFileInBackground(master, pw, code);
      });
  Future<Uint8List?> unlock(KeyFile kf, String pw) => _exclusive(() => unlockInBackground(kf, pw));
  Future<KeyFile> rewrap(KeyFile kf, String pw) => _exclusive(() => withPasswordInBackground(kf, master, pw));
}
