import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/export.dart';

import '../i18n.dart';
import 'sync_engine.dart';

/// Verschlüsselung der Dropbox-Kopie.
///
/// Aufbau:
/// * Ein zufälliger **Hauptschlüssel** (32 Byte) verschlüsselt alle Dateien.
/// * Der Hauptschlüssel liegt in der Dropbox in `crypt.json`, selbst verschlüsselt
///   a) mit einem Schlüssel aus dem Passwort (Argon2id, absichtlich langsam) und
///   b) mit einem Schlüssel aus dem Wiederherstellungs-Code.
///   Ein Passwortwechsel verschlüsselt also nur `crypt.json` neu, nicht alle Dateien.
/// * Jede Datei: `IDEENC01` + 16 Byte Prüfwert + AES-256-CTR(Inhalt). Der Prüfwert ist
///   HMAC-SHA256(Pfad, Inhalt) und zugleich der Startwert für CTR (Bauweise wie AES-SIV,
///   RFC 5297): Beim Entschlüsseln wird er neu berechnet, so fallen falsche Schlüssel,
///   Veränderungen und an einen anderen Pfad kopierte Dateien auf.
/// * Gleicher Inhalt ergibt dadurch dieselbe verschlüsselte Datei. So erkennt der Abgleich
///   unveränderte Dateien, ohne sie herunterzuladen. Verraten wird nur, ob sich eine Datei geändert hat.
/// * Kein AES-GCM für die Dateien: in reinem Dart etwa 30-mal langsamer als CTR + HMAC.
/// * Auf den Geräten bleiben die Daten lesbar (so gewünscht); geschützt ist die Dropbox.

/// Erkennungszeichen am Anfang jeder verschlüsselten Datei.
final encMagic = Uint8List.fromList(ascii.encode('IDEENC01'));
const _nonceLen = 12; // AES-GCM in crypt.json
const _tagLen = 16;
const _ivLen = 16;

/// Dateien, die unverschlüsselt bleiben: die Formatnummer (ältere Apps müssen sie lesen
/// können, um nicht mehr abzugleichen) und die Schlüsseldatei selbst.
const plainFiles = {'format.json', 'crypt.json'};

final _rnd = Random.secure();
Uint8List randomBytes(int n) => Uint8List.fromList(List.generate(n, (_) => _rnd.nextInt(256)));

Uint8List _hmac(List<int> key, List<int> data) => Uint8List.fromList(c.Hmac(c.sha256, key).convert(data).bytes);

bool _startsWithMagic(List<int> b) {
  if (b.length < encMagic.length) return false;
  for (var i = 0; i < encMagic.length; i++) {
    if (b[i] != encMagic[i]) return false;
  }
  return true;
}

GCMBlockCipher _gcm(bool encrypt, Uint8List key, Uint8List nonce, Uint8List aad) =>
    GCMBlockCipher(AESEngine())..init(encrypt, AEADParameters(KeyParameter(key), _tagLen * 8, nonce, aad));

class CryptoException implements Exception {
  CryptoException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Ver- und Entschlüsselt Dateien mit dem Hauptschlüssel (AES-256-SIV-Bauweise aus CTR + HMAC).
class FileCrypto {
  FileCrypto(Uint8List master)
      : _encKey = _hmac(master, utf8.encode('ideenablage/enc')),
        _macKey = _hmac(master, utf8.encode('ideenablage/mac'));

  final Uint8List _encKey;
  final Uint8List _macKey;

  static bool handles(String rel) => !plainFiles.contains(rel.toLowerCase());
  static Uint8List _aad(String rel) => Uint8List.fromList(utf8.encode(rel.toLowerCase()));

  /// Prüfwert über Pfad und Inhalt; dient zugleich als Startwert für AES-CTR.
  ByteConversionSink _startIv(String rel, _Sink out) => c.Hmac(c.sha256, _macKey).startChunkedConversion(out)
    ..add(_aad(rel))
    ..add(const [0]);

  static Uint8List _ivOf(_Sink s) => Uint8List.fromList(s.value!.bytes.sublist(0, _ivLen));

  CTRStreamCipher _ctr(Uint8List iv) =>
      CTRStreamCipher(AESEngine())..init(true, ParametersWithIV(KeyParameter(_encKey), Uint8List.fromList(iv)));

  Uint8List encryptBytes(List<int> plain, String rel) {
    final sink = _Sink();
    _startIv(rel, sink)
      ..add(plain)
      ..close();
    final iv = _ivOf(sink);
    final ct = _ctr(iv).process(Uint8List.fromList(plain));
    return Uint8List.fromList([...encMagic, ...iv, ...ct]);
  }

  /// Entschlüsselt [data]. Unverschlüsselte Dateien (ohne Kennung) kommen unverändert zurück:
  /// so werden alte, noch lesbare Dateien in der Dropbox beim Umstellen einfach übernommen.
  Uint8List decryptBytes(List<int> data, String rel) {
    if (!_startsWithMagic(data)) return Uint8List.fromList(data);
    if (data.length < encMagic.length + _ivLen) throw CryptoException(tr('Datei beschädigt: {0}', {'0': rel}));
    final iv = Uint8List.fromList(data.sublist(encMagic.length, encMagic.length + _ivLen));
    final plain = _ctr(iv).process(Uint8List.fromList(data.sublist(encMagic.length + _ivLen)));
    final sink = _Sink();
    _startIv(rel, sink)
      ..add(plain)
      ..close();
    if (!_same(_ivOf(sink), iv)) throw CryptoException(tr('Falscher Schlüssel oder beschädigte Datei: {0}', {'0': rel}));
    return plain;
  }

  /// Verschlüsselt die Datei [plain] nach [out], in Stücken (auch große Anhänge passen).
  Future<void> encryptFile(File plain, File out, String rel) async {
    // Erst den Startwert aus dem ganzen Inhalt berechnen, dann verschlüsseln: zwei Durchgänge.
    final sink = _Sink();
    final mac = _startIv(rel, sink);
    await for (final chunk in plain.openRead()) {
      mac.add(chunk);
    }
    mac.close();
    final iv = _ivOf(sink);
    final ctr = _ctr(iv);
    final w = out.openWrite();
    try {
      w.add(encMagic);
      w.add(iv);
      await for (final chunk in plain.openRead()) {
        w.add(ctr.process(Uint8List.fromList(chunk)));
      }
    } finally {
      await w.close();
    }
  }

  /// Entschlüsselt [cipher] nach [out]. Ohne Kennung wird die Datei nur kopiert.
  Future<void> decryptFile(File cipher, File out, String rel) async {
    final raf = await cipher.open();
    late Uint8List head;
    try {
      head = await raf.read(encMagic.length + _ivLen);
    } finally {
      await raf.close();
    }
    if (!_startsWithMagic(head)) {
      await cipher.copy(out.path);
      return;
    }
    if (head.length < encMagic.length + _ivLen) throw CryptoException(tr('Datei beschädigt: {0}', {'0': rel}));
    final iv = Uint8List.fromList(head.sublist(encMagic.length));
    final ctr = _ctr(iv);
    final sink = _Sink();
    final mac = _startIv(rel, sink);
    final tmp = File('${out.path}.dec.tmp');
    final w = tmp.openWrite();
    try {
      await for (final chunk in cipher.openRead(encMagic.length + _ivLen)) {
        final plain = ctr.process(Uint8List.fromList(chunk));
        mac.add(plain);
        w.add(plain);
      }
      mac.close();
      await w.close();
    } catch (_) {
      await w.close();
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    if (!_same(_ivOf(sink), iv)) {
      await tmp.delete();
      throw CryptoException(tr('Falscher Schlüssel oder beschädigte Datei: {0}', {'0': rel}));
    }
    await tmp.rename(out.path);
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

class _Sink implements Sink<c.Digest> {
  c.Digest? value;
  @override
  void add(c.Digest data) => value = data;
  @override
  void close() {}
}

/// Größere Dateien in einem eigenen Isolate verarbeiten, damit die Oberfläche flüssig bleibt.
Future<void> encryptFileInBackground(Uint8List master, String plainPath, String outPath, String rel) =>
    Isolate.run(() => FileCrypto(master).encryptFile(File(plainPath), File(outPath), rel));

Future<void> decryptFileInBackground(Uint8List master, String cipherPath, String outPath, String rel) =>
    Isolate.run(() => FileCrypto(master).decryptFile(File(cipherPath), File(outPath), rel));

// ---- Schlüsseldatei crypt.json ----

// Argon2id dauert spürbar: im eigenen Isolate rechnen. Wichtig: nur aus Funktionen auf oberster
// Ebene starten. Eine Funktion innerhalb einer Methode nimmt ihre ganze Umgebung mit (z. B. den
// SyncService), und die lässt sich nicht an ein Isolate schicken.

Future<KeyFile> createKeyFileInBackground(Uint8List master, String password, String recoveryCode) =>
    Isolate.run(() => KeyFile.create(master, password, recoveryCode));

Future<Uint8List?> unlockInBackground(KeyFile kf, String password) =>
    Isolate.run(() => kf.unlockWithPassword(password));

Future<KeyFile> withPasswordInBackground(KeyFile kf, Uint8List master, String password) =>
    Isolate.run(() => kf.withPassword(master, password));

/// Einstellungen für Argon2id. Standard nach OWASP (19 MiB, 2 Durchgänge).
class KdfParams {
  const KdfParams({this.memoryKiB = 19456, this.iterations = 2, this.lanes = 1});
  final int memoryKiB;
  final int iterations;
  final int lanes;
}

Uint8List deriveKeyFromPassword(String password, Uint8List salt, KdfParams params) {
  final gen = Argon2BytesGenerator()
    ..init(Argon2Parameters(
      Argon2Parameters.ARGON2_id,
      salt,
      desiredKeyLength: 32,
      iterations: params.iterations,
      memory: params.memoryKiB,
      lanes: params.lanes,
      version: Argon2Parameters.ARGON2_VERSION_13,
    ));
  return gen.process(Uint8List.fromList(utf8.encode(password)));
}

/// Wiederherstellungs-Code: 25 Zeichen in 5er-Gruppen, ohne leicht verwechselbare Zeichen.
const _codeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
String newRecoveryCode() {
  final b = StringBuffer();
  for (var i = 0; i < 25; i++) {
    if (i > 0 && i % 5 == 0) b.write('-');
    b.write(_codeAlphabet[_rnd.nextInt(_codeAlphabet.length)]);
  }
  return b.toString();
}

String normalizeRecoveryCode(String s) => s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// Der Code hat genug Zufall (25 Zeichen aus 31 ≈ 124 Bit), ein schnelles Ableiten reicht.
Uint8List _keyFromRecovery(String code, Uint8List salt) =>
    _hmac(salt, utf8.encode('ideenablage/recovery/${normalizeRecoveryCode(code)}'));

Uint8List _wrap(Uint8List kek, Uint8List master, String label) {
  final nonce = randomBytes(_nonceLen);
  final ct = _gcm(true, kek, nonce, Uint8List.fromList(utf8.encode(label))).process(master);
  return Uint8List.fromList([...nonce, ...ct]);
}

Uint8List? _unwrap(Uint8List kek, Uint8List wrapped, String label) {
  try {
    return _gcm(false, kek, wrapped.sublist(0, _nonceLen), Uint8List.fromList(utf8.encode(label)))
        .process(wrapped.sublist(_nonceLen));
  } on InvalidCipherTextException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// Inhalt von `crypt.json` in der Dropbox.
class KeyFile {
  KeyFile._(this.json);
  final Map<String, dynamic> json;

  /// Neue Schlüsseldatei für [master], geschützt mit [password] und [recoveryCode].
  static KeyFile create(Uint8List master, String password, String recoveryCode, {KdfParams kdf = const KdfParams()}) {
    final salt = randomBytes(16);
    final rsalt = randomBytes(16);
    final pwKey = deriveKeyFromPassword(password, salt, kdf);
    return KeyFile._({
      'version': 1,
      'keyId': base64Url.encode(randomBytes(9)),
      'note': 'Ideenablage: Schlüssel der verschlüsselten Daten. Nicht löschen.',
      'kdf': {'name': 'argon2id', 'memoryKiB': kdf.memoryKiB, 'iterations': kdf.iterations, 'lanes': kdf.lanes},
      'salt': base64Encode(salt),
      'byPassword': base64Encode(_wrap(pwKey, master, 'password')),
      'recoverySalt': base64Encode(rsalt),
      'byRecovery': base64Encode(_wrap(_keyFromRecovery(recoveryCode, rsalt), master, 'recovery')),
    });
  }

  static KeyFile parse(String s) => KeyFile._(jsonDecode(s) as Map<String, dynamic>);

  /// Zufällige Kennung des Hauptschlüssels: ändert sich nur, wenn neu verschlüsselt wird.
  String get keyId => json['keyId'] as String;

  KdfParams get kdf {
    final k = json['kdf'] as Map<String, dynamic>;
    return KdfParams(memoryKiB: k['memoryKiB'] as int, iterations: k['iterations'] as int, lanes: k['lanes'] as int);
  }

  /// Hauptschlüssel aus dem Passwort, oder null bei falschem Passwort.
  Uint8List? unlockWithPassword(String password) {
    final key = deriveKeyFromPassword(password, base64Decode(json['salt'] as String), kdf);
    return _unwrap(key, base64Decode(json['byPassword'] as String), 'password');
  }

  /// Hauptschlüssel aus dem Wiederherstellungs-Code, oder null bei falschem Code.
  Uint8List? unlockWithRecovery(String code) =>
      _unwrap(_keyFromRecovery(code, base64Decode(json['recoverySalt'] as String)),
          base64Decode(json['byRecovery'] as String), 'recovery');

  /// Neues Passwort für denselben Hauptschlüssel (der Wiederherstellungs-Code bleibt gültig).
  KeyFile withPassword(Uint8List master, String password) {
    final salt = randomBytes(16);
    final kdfNow = kdf;
    return KeyFile._({
      ...json,
      'salt': base64Encode(salt),
      'byPassword': base64Encode(_wrap(deriveKeyFromPassword(password, salt, kdfNow), master, 'password')),
    });
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(json);
}


/// Verschlüsselung für den Abgleich (siehe [SyncCodec]).
class CryptoCodec implements SyncCodec {
  CryptoCodec(this.master, this.keyId, {Directory? tempDir})
      : _crypto = FileCrypto(master),
        tempDir = tempDir ?? Directory('${Directory.systemTemp.path}/ideenablage-sync');
  final Uint8List master;
  final String keyId;

  /// Ordner für Zwischendateien (auf Android der Cache-Ordner der App).
  final Directory tempDir;
  final FileCrypto _crypto;

  /// Bis zu dieser Größe im Speicher, darüber in einem eigenen Isolate über eine Datei.
  static const _inMemory = 2 * 1024 * 1024;

  @override
  String get id => 'enc:$keyId';

  @override
  bool handles(String rel) => FileCrypto.handles(rel);

  @override
  bool isEncoded(List<int> head) => _startsWithMagic(head);

  Future<File> _tempFile() async {
    await tempDir.create(recursive: true);
    return File('${tempDir.path}/${base64Url.encode(randomBytes(9))}.enc');
  }

  @override
  Future<String> encodedHash(File f, String rel) async {
    if (await f.length() <= _inMemory) {
      return dropboxContentHash(_crypto.encryptBytes(await f.readAsBytes(), rel));
    }
    final tmp = await encodeToTemp(f, rel);
    try {
      return await dropboxContentHashOfFile(tmp);
    } finally {
      await tmp.delete();
    }
  }

  @override
  Future<File> encodeToTemp(File f, String rel) async {
    final out = await _tempFile();
    if (await f.length() <= _inMemory) {
      await out.writeAsBytes(_crypto.encryptBytes(await f.readAsBytes(), rel));
    } else {
      await encryptFileInBackground(master, f.path, out.path, rel);
    }
    return out;
  }

  @override
  Future<void> decodeFile(File src, File dst, String rel) async {
    if (await src.length() <= _inMemory) {
      final tmp = File('${dst.path}.dec.tmp');
      await tmp.writeAsBytes(_crypto.decryptBytes(await src.readAsBytes(), rel));
      await tmp.rename(dst.path);
    } else {
      await decryptFileInBackground(master, src.path, dst.path, rel);
    }
  }

  @override
  List<int> decodeBytes(List<int> data, String rel) => _crypto.decryptBytes(data, rel);
}
