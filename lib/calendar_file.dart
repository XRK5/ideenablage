import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'export.dart';
import 'linux_desktop.dart';
import 'store.dart';

/// Hält auf Wunsch eine .ics-Datei mit den eigenen Terminen aktuell. KDE (KOrganizer, Merkuro, Plasma-Uhr)
/// liest sie als „ICal-Kalenderdatei“ und merkt Änderungen selbst. Nur in diese Richtung und ohne
/// Erinnerungen, denn die zeigt schon die App.
class CalendarFile {
  CalendarFile(this.store);
  final AppStore store;
  Timer? _soon;
  bool _on = false;
  String? _last;

  static bool offered(AppStore store) => LinuxDesktop.isLinux && (LinuxDesktop.isKde || store.calendarFile);

  static File of(AppStore store) => File(p.join(store.cacheDir.parent.path, 'Ideenablage-Termine.ics'));

  void start() {
    if (!LinuxDesktop.isLinux) return;
    store.addListener(_changed);
    _changed();
  }

  void _changed() {
    if (store.calendarFile != _on) {
      // Gerade ein- oder ausgeschaltet: gleich schreiben, der Pfad wird als Nächstes gebraucht.
      unawaited(write());
    } else if (_on) {
      _soon?.cancel();
      _soon = Timer(const Duration(seconds: 2), write);
    }
  }

  /// Schreibt die Datei, falls sich an den Terminen etwas geändert hat. Ausgeschaltet bleibt ein leerer
  /// Kalender zurück, damit KDE nicht auf einem alten Stand stehen bleibt.
  Future<void> write() async {
    _soon?.cancel();
    if (!store.calendarFile && !_on) return;
    _on = store.calendarFile;
    final text = eventsToIcs(_on ? store.events : const [], reminders: false);
    if (text == _last) return;
    _last = text;
    try {
      final f = of(store);
      // Der Mini-Kalender läuft nebenher und schreibt dieselbe Datei.
      if (await f.exists() && await f.readAsString() == text) return;
      final tmp = File('${f.path}.$pid.tmp');
      await tmp.writeAsString(text);
      await tmp.rename(f.path);
    } catch (e) {
      _last = null;
      debugPrint('Kalenderdatei nicht geschrieben: $e');
    }
  }
}
