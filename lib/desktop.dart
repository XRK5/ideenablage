import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'linux_desktop.dart';

/// Mini-Kalender und Fenster auf dem PC: gleiche Bedienung unter Linux und Windows.
///
/// Linux: KDE-Fensterregel und Autostart-Datei (siehe linux_desktop.dart).
/// Windows: erledigt die Fensterhülle (windows/runner/flutter_window.cpp) über den Kanal „ideenablage/window“.
class Desktop {
  Desktop._();

  static const _channel = MethodChannel('ideenablage/window');

  static bool get isLinux => !kIsWeb && Platform.isLinux;
  static bool get isWindows => !kIsWeb && Platform.isWindows;

  /// Gibt es hier den Mini-Kalender?
  static bool get hasMiniCalendar => isLinux || isWindows;

  /// Lässt sich der Mini-Kalender auf dem Desktop festmachen? (Linux nur unter KDE.)
  static bool get canPin => isWindows || (isLinux && LinuxDesktop.isKde);

  static Future<bool> isPinned() async {
    if (isLinux) return LinuxDesktop.pinned;
    if (isWindows) return await _call<bool>('isPinned') ?? false;
    return false;
  }

  /// Festmachen oder lösen. Unter Linux startet der Mini-Kalender dafür neu (beendet diesen hier).
  static Future<void> setPinned(bool on) async {
    if (isLinux) {
      await LinuxDesktop.setPinned(on);
      // Neu starten, damit KDE die Regel sicher auf das Fenster anwendet.
      await LinuxDesktop.restartMiniCalendar();
      exit(0);
    }
    if (isWindows) await _call('setPinned', on);
  }

  /// Ältere Linux-Versionen ließen KWin die Größe merken: Regel auffrischen.
  static void refreshPinRule() {
    if (isLinux) LinuxDesktop.updatePinRule();
  }

  static Future<bool> getAutostart() async {
    if (isLinux) return LinuxDesktop.autostart;
    if (isWindows) return await _call<bool>('getAutostart') ?? false;
    return false;
  }

  static Future<void> setAutostart(bool on) async {
    if (isLinux) return LinuxDesktop.setAutostart(on);
    if (isWindows) await _call('setAutostart', on);
  }

  static Future<void> startMove() => isLinux ? LinuxDesktop.startMove() : _call('startMove');
  static Future<void> startResize() => isLinux ? LinuxDesktop.startResize() : _call('startResize');

  /// Öffnet die große App. Ist sie schon offen, kommt ihr Fenster nach vorne.
  static Future<void> openMainApp() => isLinux ? LinuxDesktop.openMainApp() : _startWindows([]);

  static Future<void> openMiniCalendar() => isLinux ? LinuxDesktop.openMiniCalendar() : _startWindows(['--widget']);

  static bool get softwareRendering => LinuxDesktop.softwareRendering;

  static Future<void> _startWindows(List<String> args) async {
    // Windows lässt ein neues Fenster nur nach vorne, wenn das aktive Programm es erlaubt.
    await _call('allowForeground');
    try {
      await Process.start(Platform.resolvedExecutable, args, mode: ProcessStartMode.detached);
    } catch (e) {
      debugPrint('Start fehlgeschlagen: $e');
    }
  }

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('Fenster: $method nicht möglich: $e');
      return null;
    }
  }
}
