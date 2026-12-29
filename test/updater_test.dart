import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ideenablage/linux_desktop.dart';
import 'package:ideenablage/updater.dart';

Map<String, dynamic> _release(String tag, {List<Map<String, dynamic>> assets = const []}) => {
      'tag_name': tag,
      'html_url': 'https://github.com/XRK5/ideenablage/releases/tag/$tag',
      'draft': false,
      'prerelease': false,
      'assets': assets,
    };

void main() {
  test('Versionen vergleichen', () {
    expect(Updater.isNewer('v1.16.0', '1.15.0'), isTrue);
    expect(Updater.isNewer('1.15.10', '1.15.9'), isTrue);
    expect(Updater.isNewer('2.0.0', '1.99.99'), isTrue);
    expect(Updater.isNewer('v1.15.0', '1.15.0'), isFalse);
    expect(Updater.isNewer('1.14.3', '1.15.0'), isFalse);
    expect(Updater.isNewer('1.16', '1.15.9'), isTrue);
  });

  test('Release mit passender Datei für die AppImage', () {
    final info = Updater.parseRelease(
      _release('v1.16.0', assets: [
        {'name': 'Ideenablage.apk', 'browser_download_url': 'https://x/apk', 'size': 1},
        {
          'name': 'Ideenablage-x86_64.AppImage',
          'browser_download_url': 'https://x/appimage',
          'size': 42,
          'digest': 'sha256:abc',
        },
      ]),
      current: '1.15.0',
      kind: UpdateKind.appImage,
    )!;
    expect(info.version, '1.16.0');
    expect(info.downloadUrl, 'https://x/appimage');
    expect(info.size, 42);
    expect(info.sha256, 'abc');
  });

  test('Gleiche Version, Vorabversion oder fehlende Datei', () {
    expect(Updater.parseRelease(_release('v1.15.0'), current: '1.15.0', kind: UpdateKind.windows), isNull);
    expect(
      Updater.parseRelease({..._release('v1.16.0'), 'prerelease': true}, current: '1.15.0', kind: UpdateKind.windows),
      isNull,
    );
    final noAsset = Updater.parseRelease(_release('v1.16.0'), current: '1.15.0', kind: UpdateKind.windows)!;
    expect(noAsset.downloadUrl, isNull);
    expect(noAsset.pageUrl, contains('v1.16.0'));
  });

  test('Prüfung ohne Verbindung bleibt still', () async {
    final client = MockClient((_) async => http.Response('nope', 500));
    expect(await Updater.check(client: client), isNull);
    expect(() => Updater.check(client: client, quiet: false), throwsA(isA<UpdateException>()));
  });

  group('Download', () {
    late Directory dir;
    late HttpServer server;
    final bytes = utf8.encode('neue Version' * 1000);
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('upd');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) {
        r.response.contentLength = bytes.length;
        r.response.add(bytes);
        r.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    UpdateInfo info({String? hash}) => UpdateInfo(
          version: '9.9.9',
          pageUrl: 'x',
          downloadUrl: 'http://127.0.0.1:${server.port}/f',
          size: bytes.length,
          sha256: hash ?? sha256.convert(bytes).toString(),
        );

    test('lädt und prüft die Prüfsumme', () async {
      final target = File('${dir.path}/neu');
      final seen = <double>[];
      await Updater.download(info(), target, onProgress: seen.add);
      expect(await target.readAsBytes(), bytes);
      expect(seen.last, 1.0);
      expect(File('${target.path}.part').existsSync(), isFalse);
    });

    test('falsche Prüfsumme: nichts bleibt liegen', () async {
      final target = File('${dir.path}/neu');
      await expectLater(Updater.download(info(hash: 'falsch'), target), throwsA(isA<UpdateException>()));
      expect(target.existsSync(), isFalse);
      expect(File('${target.path}.part').existsSync(), isFalse);
    });
  });

  test('Startmenü-Eintrag zeigt auf die AppImage', () {
    final e = appImageDesktopEntry('/home/rick/Apps/Ideenablage-x86_64.AppImage', widget: true);
    expect(e, contains('Exec="/home/rick/Apps/Ideenablage-x86_64.AppImage" --widget\n'));
    expect(e, contains('StartupWMClass=de.ideenablage.widget\n'));
    expect(appImageDesktopEntry('/a b/x.AppImage', widget: false), contains('Exec="/a b/x.AppImage"\n'));
  });
}
