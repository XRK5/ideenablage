import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Absprache zwischen großer App und Mini-Kalender auf dem PC (zwei Programme, ein Datenordner).
///
/// - `hauptapp.lock` hält die große App, solange sie läuft. Daran sieht der Mini-Kalender, ob er
///   selbst abgleichen darf (z. B. nach dem Anmelden, wenn nur er automatisch startet).
/// - `abgleich.lock` hält der Mini-Kalender während seines Abgleichs. Startet die große App
///   gerade dann, wartet sie kurz, bis er fertig ist: So schreiben nie beide gleichzeitig.
///
/// Die Sperren gibt das System beim Beenden eines Programms von selbst frei (auch nach einem Absturz).
class ProcessLocks {
  ProcessLocks._();

  static const mainAppLock = 'hauptapp.lock';
  static const syncLock = 'abgleich.lock';

  static RandomAccessFile? _mainApp;

  static Future<File> _file(String name, [String? dir]) async =>
      File(p.join(dir ?? (await getApplicationSupportDirectory()).path, name));

  /// Versucht die Sperre sofort zu bekommen; null, wenn ein anderes Programm sie hält.
  static Future<RandomAccessFile?> tryLock(String name, {String? dir}) async {
    RandomAccessFile? raf;
    try {
      final f = await _file(name, dir);
      await f.parent.create(recursive: true);
      raf = await f.open(mode: FileMode.append);
      await raf.lock(FileLock.exclusive);
      return raf;
    } catch (_) {
      await raf?.close();
      return null;
    }
  }

  static Future<void> release(RandomAccessFile? raf) async {
    if (raf == null) return;
    try {
      await raf.unlock();
    } catch (_) {}
    try {
      await raf.close();
    } catch (_) {}
  }

  /// Große App: Sperre bis zum Beenden halten.
  static Future<void> holdMainApp({String? dir}) async {
    _mainApp ??= await tryLock(mainAppLock, dir: dir);
  }

  /// Läuft die große App gerade? (Nur aus dem Mini-Kalender fragen.)
  static Future<bool> mainAppRunning({String? dir}) async {
    final raf = await tryLock(mainAppLock, dir: dir);
    if (raf == null) return true;
    await release(raf);
    return false;
  }

  /// Große App beim Start: einen laufenden Abgleich des Mini-Kalenders abwarten (höchstens [max]).
  static Future<void> waitForWidgetSync({Duration max = const Duration(seconds: 20), String? dir}) async {
    final end = DateTime.now().add(max);
    while (true) {
      final raf = await tryLock(syncLock, dir: dir);
      if (raf != null) {
        await release(raf);
        return;
      }
      if (DateTime.now().isAfter(end)) return;
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }
}
