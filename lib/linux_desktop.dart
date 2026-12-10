import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Hilfen für den Mini-Kalender auf dem Linux-Desktop (KDE-Fensterregel, Autostart, Starten).
class LinuxDesktop {
  LinuxDesktop._();

  /// Fensterklasse des Mini-Kalenders (wird in linux/runner/my_application.cc gesetzt).
  static const widgetClass = 'de.ideenablage.widget';

  /// Abschnittsname unserer Regel in kwinrulesrc.
  static const ruleId = 'ideenablage-minikalender';

  static const _channel = MethodChannel('ideenablage/window');

  static bool get isLinux => !kIsWeb && Platform.isLinux;

  static bool get isKde =>
      (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '').toUpperCase().contains('KDE');

  static String get _configDir {
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.isNotEmpty) return xdg;
    return p.join(Platform.environment['HOME'] ?? '', '.config');
  }

  static File get _rulesFile => File(p.join(_configDir, 'kwinrulesrc'));
  static File get _autostartFile => File(p.join(_configDir, 'autostart', 'ideenablage-minikalender.desktop'));

  /// Startet das Verschieben des rahmenlosen Fensters (beim Ziehen an der Kopfzeile).
  static Future<void> startMove() async {
    try {
      await _channel.invokeMethod('startMove');
    } catch (e) {
      debugPrint('Verschieben nicht möglich: $e');
    }
  }

  // ---- Starten ----
  /// Öffnet die große App. Ist sie schon offen, kommt ihr Fenster nach vorne.
  static Future<void> openMainApp() => _start([]);

  static Future<void> openMiniCalendar() => _start(['--widget']);

  static Future<void> _start(List<String> args) async {
    try {
      await Process.start(Platform.resolvedExecutable, args, mode: ProcessStartMode.detached);
    } catch (e) {
      debugPrint('Start fehlgeschlagen: $e');
    }
  }

  // ---- Beim Anmelden starten ----
  static bool get autostart => _autostartFile.existsSync();

  static Future<void> setAutostart(bool on) async {
    final f = _autostartFile;
    if (!on) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.parent.create(recursive: true);
    await f.writeAsString('[Desktop Entry]\n'
        'Type=Application\n'
        'Name=Ideenablage Mini-Kalender\n'
        'Comment=Kalenderübersicht auf dem Desktop\n'
        'Exec="${Platform.resolvedExecutable}" --widget\n'
        'Icon=ideenablage\n'
        'X-GNOME-Autostart-enabled=true\n');
  }

  // ---- KDE-Fensterregel: rahmenlos, hinter allen Fenstern, auf allen Arbeitsflächen ----
  static bool get pinned {
    final f = _rulesFile;
    return f.existsSync() && f.readAsStringSync().contains('[$ruleId]');
  }

  static Future<void> setPinned(bool on) async {
    final f = _rulesFile;
    final old = await f.exists() ? await f.readAsString() : '';
    await f.parent.create(recursive: true);
    await f.writeAsString(applyKwinRule(old, on ? pinRule : null));
    await _reconfigureKwin();
  }

  /// Regel für KWin. 2 = erzwingen, 4 = merken (Position und Größe bleiben nach dem Neustart).
  static const pinRule = <String, String>{
    'Description': 'Ideenablage Mini-Kalender',
    'wmclass': widgetClass,
    'wmclassmatch': '1',
    'wmclasscomplete': 'false',
    'below': 'true',
    'belowrule': '2',
    'noborder': 'true',
    'noborderrule': '2',
    'skiptaskbar': 'true',
    'skiptaskbarrule': '2',
    'skippager': 'true',
    'skippagerrule': '2',
    'skipswitcher': 'true',
    'skipswitcherrule': '2',
    'desktops': r'\0',
    'desktopsrule': '2',
    'positionrule': '4',
    'sizerule': '4',
  };

  static Future<void> _reconfigureKwin() async {
    final tries = [
      ['dbus-send', '--session', '--type=method_call', '--dest=org.kde.KWin', '/KWin', 'org.kde.KWin.reconfigure'],
      ['qdbus6', 'org.kde.KWin', '/KWin', 'reconfigure'],
      ['qdbus', 'org.kde.KWin', '/KWin', 'reconfigure'],
    ];
    for (final t in tries) {
      try {
        final r = await Process.run(t.first, t.sublist(1));
        if (r.exitCode == 0) return;
      } catch (_) {
        // Programm nicht vorhanden: nächstes probieren.
      }
    }
  }
}

/// Fügt unsere Regel in den Inhalt von kwinrulesrc ein (oder entfernt sie bei `rule == null`).
/// Andere Regeln und Einträge bleiben unverändert.
String applyKwinRule(String content, Map<String, String>? rule, {String id = LinuxDesktop.ruleId}) {
  // In Abschnitte zerlegen: Name -> Zeilen (Reihenfolge bleibt erhalten).
  final sections = <String, List<String>>{};
  final order = <String>[];
  var current = '';
  sections[current] = [];
  order.add(current);
  for (final line in content.split('\n')) {
    final m = RegExp(r'^\[(.+)\]\s*$').firstMatch(line.trim());
    if (m != null) {
      current = m.group(1)!;
      if (!sections.containsKey(current)) order.add(current);
      sections[current] = [];
      continue;
    }
    sections[current]!.add(line);
  }

  // Unsere alte Regel entfernen.
  sections.remove(id);
  order.remove(id);

  // [General]: rules-Liste und count anpassen.
  final general = sections.putIfAbsent('General', () {
    order.add('General');
    return [];
  });
  var ids = <String>[];
  for (final l in general) {
    if (l.startsWith('rules=')) {
      ids = l.substring(6).split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    }
  }
  ids.remove(id);
  if (rule != null) ids.add(id);
  general.removeWhere((l) => l.startsWith('rules=') || l.startsWith('count=') || l.trim().isEmpty);
  general.insert(0, 'count=${ids.length}');
  general.insert(1, 'rules=${ids.join(',')}');

  if (rule != null) {
    sections[id] = [for (final e in rule.entries) '${e.key}=${e.value}'];
    order.add(id);
  }

  final out = StringBuffer();
  for (final name in order) {
    final lines = sections[name]!;
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    if (name.isEmpty) {
      if (lines.isEmpty) continue;
      out.writeln(lines.join('\n'));
      out.writeln();
      continue;
    }
    out.writeln('[$name]');
    for (final l in lines) {
      out.writeln(l);
    }
    out.writeln();
  }
  return out.toString();
}
