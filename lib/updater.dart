import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_info.dart';
import 'github_roots.dart';
import 'i18n.dart';

/// Wie diese Installation aktualisiert wird.
enum UpdateKind {
  /// Linux-AppImage: neue Datei laden, alte ersetzen, neu starten.
  appImage,

  /// Windows (Installer): neuen Installer laden und still ausführen, er startet die App neu.
  windows,

  /// Android: APK in der App laden und an den Paket-Installer geben (alte Version schließt sich).
  android,

  /// pacman, tar.gz o. Ä.: Updates kommen über die Paketverwaltung, die App prüft nichts.
  none,
}

/// Ein neueres Release auf GitHub.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.pageUrl,
    this.downloadUrl,
    this.size,
    this.sha256,
  });

  final String version;

  /// Release-Seite („Was ist neu?“).
  final String pageUrl;

  /// Passende Datei für diese Installation (fehlt, wenn das Release keine hat).
  final String? downloadUrl;
  final int? size;

  /// Prüfsumme der Datei, wenn GitHub sie mitliefert.
  final String? sha256;
}

/// Prüft auf neue Versionen (GitHub-Releases) und installiert sie.
class Updater {
  Updater._();

  static const repo = 'XRK5/ideenablage';
  static const releasesPage = 'https://github.com/$repo/releases/latest';

  /// Dateinamen im Release.
  static const appImageAsset = 'Ideenablage-x86_64.AppImage';
  static const windowsAsset = 'Ideenablage-Windows-Setup.exe';
  static const androidAsset = 'Ideenablage.apk';

  /// Pfad der laufenden AppImage (setzt die AppImage selbst), sonst `null`.
  static String? get appImagePath {
    if (kIsWeb || !Platform.isLinux) return null;
    final v = Platform.environment['APPIMAGE'];
    return v == null || v.isEmpty ? null : v;
  }

  static UpdateKind get kind {
    if (kIsWeb) return UpdateKind.none;
    if (Platform.isAndroid) return UpdateKind.android;
    if (Platform.isLinux) return appImagePath != null ? UpdateKind.appImage : UpdateKind.none;
    if (Platform.isWindows) {
      // Nur die per Installer eingerichtete App (daneben liegt das Deinstallationsprogramm).
      final dir = File(Platform.resolvedExecutable).parent.path;
      return File(p.join(dir, 'unins000.exe')).existsSync() ? UpdateKind.windows : UpdateKind.none;
    }
    return UpdateKind.none;
  }

  /// HTTP-Verbindung zu GitHub. Unter Windows mit eigenen Stammzertifikaten,
  /// weil Windows sie Dart nicht immer bereitstellt („Keine Verbindung zu GitHub“).
  static http.Client newClient() {
    if (kIsWeb || !Platform.isWindows) return http.Client();
    final ctx = SecurityContext(withTrustedRoots: true);
    // Einzeln hinzufügen: ist eines schon vorhanden, bleiben die anderen trotzdem drin.
    for (final m in RegExp(r'-----BEGIN CERTIFICATE-----[^-]+-----END CERTIFICATE-----').allMatches(githubRootCertificates)) {
      try {
        ctx.setTrustedCertificatesBytes(utf8.encode(m.group(0)!));
      } catch (e) {
        debugPrint('GitHub-Zertifikat übersprungen: $e');
      }
    }
    return IOClient(HttpClient(context: ctx));
  }

  static String? assetFor(UpdateKind k) => switch (k) {
        UpdateKind.appImage => appImageAsset,
        UpdateKind.windows => windowsAsset,
        UpdateKind.android => androidAsset,
        UpdateKind.none => null,
      };

  /// Ist Version [a] neuer als [b]? (z. B. „1.16.0“ > „1.15.2“; ein „v“ vorne ist egal.)
  static bool isNewer(String a, String b) {
    List<int> parts(String v) => v
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[+\-]'))
        .first
        .split('.')
        .map((x) => int.tryParse(x) ?? 0)
        .toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d > 0;
    }
    return false;
  }

  /// Liest das Release-JSON von GitHub. Gibt das Update zurück, wenn es neuer ist als [current].
  static UpdateInfo? parseRelease(Map<String, dynamic> json, {String current = appVersion, UpdateKind? kind}) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tag = (json['tag_name'] as String?) ?? '';
    if (tag.isEmpty || !isNewer(tag, current)) return null;
    final want = assetFor(kind ?? Updater.kind);
    Map<String, dynamic>? asset;
    for (final a in (json['assets'] as List? ?? const [])) {
      if (a is Map<String, dynamic> && a['name'] == want) asset = a;
    }
    final digest = asset?['digest'] as String?;
    return UpdateInfo(
      version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
      pageUrl: (json['html_url'] as String?) ?? releasesPage,
      downloadUrl: asset?['browser_download_url'] as String?,
      size: asset?['size'] as int?,
      sha256: digest != null && digest.startsWith('sha256:') ? digest.substring(7) : null,
    );
  }

  /// Fragt GitHub nach dem neuesten Release (zum Testen umlenkbar mit `IDEENABLAGE_UPDATE_FEED=adresse`). `null` = nichts Neues (oder keine Verbindung, wenn [quiet]).
  static Future<UpdateInfo?> check({http.Client? client, bool quiet = true}) async {
    final c = client ?? newClient();
    try {
      final r = await c.get(
        Uri.parse(Platform.environment['IDEENABLAGE_UPDATE_FEED'] ?? 'https://api.github.com/repos/$repo/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'Ideenablage/$appVersion'},
      ).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw UpdateException(tr('GitHub antwortet nicht wie erwartet (Fehler {0}).', {'0': r.statusCode}));
      return parseRelease(jsonDecode(r.body) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Update-Prüfung fehlgeschlagen: $e');
      if (quiet) return null;
      rethrow;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Lädt [info] nach [target] (über eine Zwischendatei daneben) und prüft Größe und Prüfsumme.
  static Future<void> download(UpdateInfo info, File target, {void Function(double)? onProgress}) async {
    final url = info.downloadUrl;
    if (url == null) throw UpdateException(tr('Keine passende Datei im Release.'));
    final part = File('${target.path}.part');
    final client = newClient();
    IOSink? sink;
    try {
      final res = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw UpdateException(tr('Download fehlgeschlagen (Fehler {0}).', {'0': res.statusCode}));
      final total = res.contentLength ?? info.size ?? 0;
      sink = part.openWrite();
      var got = 0;
      final hashSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(hashSink);
      await for (final chunk in res.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      sink = null;
      hasher.close();
      if (info.size != null && got != info.size) throw UpdateException(tr('Download unvollständig.'));
      if (info.sha256 != null && hashSink.value.toString() != info.sha256) {
        throw UpdateException(tr('Prüfsumme stimmt nicht.'));
      }
      await part.rename(target.path);
    } catch (_) {
      await sink?.close();
      if (await part.exists()) await part.delete();
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Beim Start: Reste früherer Updates löschen (Handy: heruntergeladene APK, Windows: Setup-Dateien
  /// im Temp-Ordner). Sie werden nach der Installation nicht mehr gebraucht.
  static Future<void> cleanupDownloads() async {
    try {
      if (Platform.isAndroid) {
        final dir = Directory(p.join((await getTemporaryDirectory()).path, 'updates'));
        if (!await dir.exists()) return;
        await for (final f in dir.list()) {
          // Eine neuere, noch nicht installierte Version bleibt (Installation abgebrochen).
          final v = RegExp(r'^Ideenablage-(.+)\.apk$').firstMatch(p.basename(f.path))?.group(1);
          if (v != null && isNewer(v, appVersion)) continue;
          await f.delete(recursive: true);
        }
      } else if (Platform.isWindows) {
        await for (final f in Directory.systemTemp.list()) {
          final name = p.basename(f.path);
          if (f is File && name.startsWith('Ideenablage-Setup-') && (name.endsWith('.exe') || name.endsWith('.exe.part'))) {
            try {
              await f.delete();
            } catch (_) {
              // Läuft das Setup noch (gerade erst neu gestartet): beim nächsten Start.
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Update-Reste nicht gelöscht: $e');
    }
  }

  /// AppImage: neue Version laden, die laufende Datei ersetzen und neu starten.
  /// Vorher sollte alles gespeichert sein: die App beendet sich danach.
  static Future<void> installAppImage(UpdateInfo info, {void Function(double)? onProgress}) async {
    final path = appImagePath;
    if (path == null) throw UpdateException(tr('Diese App läuft nicht als AppImage.'));
    final dir = File(path).parent;
    final probe = File(p.join(dir.path, '.ideenablage-update-test'));
    try {
      await probe.writeAsString('');
      await probe.delete();
    } catch (_) {
      throw UpdateException(tr('Kein Schreibrecht in {0}.', {'0': dir.path}));
    }
    final next = File('$path.new');
    await download(info, next, onProgress: onProgress);
    final chmod = await Process.run('chmod', ['755', next.path]);
    if (chmod.exitCode != 0) throw UpdateException(tr('Datei nicht ausführbar.'));
    // Unter Linux darf man eine laufende Datei ersetzen: die alte Version läuft bis zum Beenden weiter.
    await next.rename(path);
    // Neue Version erst starten, wenn diese beendet ist (sonst gibt der Start nur das alte Fenster nach vorne).
    await Process.start(
      'sh',
      ['-c', 'while kill -0 "\$1" 2>/dev/null; do sleep 0.2; done; exec "\$0"', path, '$pid'],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  /// Windows: Installer laden und still starten. Er schließt die App, ersetzt sie und startet sie neu.
  static Future<void> installWindows(UpdateInfo info, {void Function(double)? onProgress}) async {
    final setup = File(p.join(Directory.systemTemp.path, 'Ideenablage-Setup-${info.version}.exe'));
    await download(info, setup, onProgress: onProgress);
    await Process.start(
      setup.path,
      ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/FORCECLOSEAPPLICATIONS', '/RESTARTAPP=1'],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}

/// Android-Teil des Updates (MainActivity.kt, Kanal „ideenablage/update“).
class AndroidUpdate {
  AndroidUpdate._();
  static const _ch = MethodChannel('ideenablage/update');

  /// Darf die App Pakete installieren („Unbekannte Apps installieren“)?
  static Future<bool> canInstall() async => await _ch.invokeMethod<bool>('canInstall') ?? false;

  /// Öffnet die Einstellung, mit der Ideenablage Updates installieren darf.
  static Future<void> allowInstall() => _ch.invokeMethod('allowInstall');

  /// APK laden, prüfen und den Installer öffnen. Die laufende App schließt sich dabei
  /// (auch aus „Zuletzt verwendet“), damit nicht die alte Version offen bleibt.
  static Future<void> install(UpdateInfo info, {void Function(double)? onProgress}) async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'updates'));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    final apk = File(p.join(dir.path, 'Ideenablage-${info.version}.apk'));
    await Updater.download(info, apk, onProgress: onProgress);
    await _ch.invokeMethod('installApk', apk.path);
  }
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
