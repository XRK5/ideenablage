import 'dart:convert';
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

  /// Programm zum Starten dieser App: bei einer AppImage die AppImage-Datei selbst
  /// (das Programm darin liegt in einem Ordner, der beim Beenden verschwindet).
  static String get selfPath {
    final appImage = Platform.environment['APPIMAGE'];
    return appImage != null && appImage.isNotEmpty ? appImage : Platform.resolvedExecutable;
  }

  static String get _dataHome {
    final xdg = Platform.environment['XDG_DATA_HOME'];
    if (xdg != null && xdg.isNotEmpty) return xdg;
    return p.join(Platform.environment['HOME'] ?? '', '.local', 'share');
  }

  /// AppImage: Einträge im Startmenü anlegen (App + Mini-Kalender) und auf die aktuelle Datei zeigen lassen.
  /// Läuft bei jedem Start, damit eine verschobene AppImage weiter gefunden wird.
  static Future<void> integrateAppImage() async {
    final appImage = Platform.environment['APPIMAGE'];
    if (!isLinux || appImage == null || appImage.isEmpty) return;
    try {
      final icon = File(p.join(_dataHome, 'icons', 'hicolor', '256x256', 'apps', 'ideenablage.png'));
      final src = File(p.join(File(Platform.resolvedExecutable).parent.path, 'ideenablage.png'));
      if (!await icon.exists() && await src.exists()) {
        await icon.parent.create(recursive: true);
        await src.copy(icon.path);
      }
      final apps = Directory(p.join(_dataHome, 'applications'));
      await apps.create(recursive: true);
      Future<void> write(String name, String content) async {
        final f = File(p.join(apps.path, name));
        if (await f.exists() && await f.readAsString() == content) return;
        await f.writeAsString(content);
      }

      await write('ideenablage.desktop', appImageDesktopEntry(appImage, widget: false));
      await write('ideenablage-minikalender.desktop', appImageDesktopEntry(appImage, widget: true));
    } catch (e) {
      debugPrint('Startmenü-Eintrag nicht möglich: $e');
    }
  }

  static bool get isKde =>
      (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '').toUpperCase().contains('KDE');

  static String get _configDir {
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    if (xdg != null && xdg.isNotEmpty) return xdg;
    return p.join(Platform.environment['HOME'] ?? '', '.config');
  }

  /// Grafik-Ausgabe (ab 1.24.0): `impeller` (Standard) oder `skia`. Der Linux-Starter liest
  /// ~/.config/ideenablage/grafik.ini beim Start, die Wahl gilt also erst nach einem Neustart.
  static File get _rendererFile => File(p.join(_configDir, 'ideenablage', 'grafik.ini'));

  static String get renderer {
    try {
      final f = _rendererFile;
      if (!f.existsSync()) return 'impeller';
      return RegExp(r'^\s*Ausgabe\s*=\s*skia\s*$', multiLine: true).hasMatch(f.readAsStringSync()) ? 'skia' : 'impeller';
    } catch (_) {
      return 'impeller';
    }
  }

  static Future<void> setRenderer(String value) async {
    final f = _rendererFile;
    await f.parent.create(recursive: true);
    await f.writeAsString('[Grafik]\nAusgabe=${value == 'skia' ? 'skia' : 'impeller'}\n');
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

  /// Startet das Vergrößern/Verkleinern über den Griff unten rechts (festgemacht hat das Fenster keinen Rahmen).
  static Future<void> startResize() async {
    try {
      await _channel.invokeMethod('startResize');
    } catch (e) {
      debugPrint('Größe ändern nicht möglich: $e');
    }
  }

  // ---- Grafik ----
  /// Zeichnet die App ohne Grafikkarte (Mesa-Software-Zeichner „llvmpipe“)? Dann sind seine
  /// Arbeitsfäden im eigenen Prozess zu sehen. Erst nach dem ersten Bild aussagekräftig.
  static bool? _software;
  static bool get softwareRendering {
    if (!isLinux) return false;
    if (_software != null) return _software!;
    try {
      for (final t in Directory('/proc/self/task').listSync()) {
        final name = File('${t.path}/comm').readAsStringSync().trim();
        if (name.startsWith('llvmpipe') || name.startsWith('softpipe')) return _software = true;
      }
      return _software = false;
    } catch (_) {
      return false;
    }
  }

  // ---- Starten ----
  /// Öffnet die große App. Ist sie schon offen, kommt ihr Fenster nach vorne.
  static Future<void> openMainApp() async {
    await _start([]);
    _raiseLater(mainAppClass);
  }

  static Future<void> openMiniCalendar() async {
    await _start(['--widget']);
    // Festgemacht bleibt er absichtlich hinter allen Fenstern.
    if (!pinned) _raiseLater(widgetClass);
  }

  /// Fensterklasse der großen App (APPLICATION_ID in linux/CMakeLists.txt).
  static const mainAppClass = 'de.ideenablage.ideenablage';

  /// KDE lässt ein neu gestartetes Fenster nicht vor das aktive Fenster (Fokusschutz), auch nicht mit
  /// Start-Token. Deshalb holt ein kurzes KWin-Skript das Fenster kurz danach nach vorne.
  static void _raiseLater(String windowClass) {
    if (!isKde) return;
    Future.delayed(const Duration(milliseconds: 1200), () => raiseWithKwin(windowClass));
  }

  static Future<void> raiseWithKwin(String windowClass) async {
    final name = 'ideenablage-nach-vorne';
    File? file;
    try {
      file = File(p.join(Directory.systemTemp.path, 'ideenablage-nach-vorne-$pid.js'));
      await file.writeAsString(kwinRaiseScript(windowClass));
      // Falls ein altes Skript mit dem Namen noch geladen ist.
      await _dbus(['/Scripting', 'org.kde.kwin.Scripting.unloadScript', 'string:$name']);
      final loaded = await _dbus(['/Scripting', 'org.kde.kwin.Scripting.loadScript', 'string:${file.path}', 'string:$name']);
      final id = RegExp(r'int32\s+(-?\d+)').firstMatch(loaded ?? '')?.group(1);
      if (id == null || id.startsWith('-')) return;
      // Plasma 6: /Scripting/Script<id>, Plasma 5: /<id>.
      if (await _dbus(['/Scripting/Script$id', 'org.kde.kwin.Script.run']) == null) {
        await _dbus(['/$id', 'org.kde.kwin.Script.run']);
      }
      await Future.delayed(const Duration(milliseconds: 300));
      await _dbus(['/Scripting', 'org.kde.kwin.Scripting.unloadScript', 'string:$name']);
    } catch (e) {
      debugPrint('Nach vorne holen nicht möglich: $e');
    } finally {
      try {
        await file?.delete();
      } catch (_) {}
    }
  }

  /// Ruft eine KWin-Methode über D-Bus auf; Ausgabe oder null bei Fehler.
  static Future<String?> _dbus(List<String> args) async {
    try {
      final r = await Process.run('dbus-send', [
        '--session', '--print-reply', '--dest=org.kde.KWin', args.first, ...args.sublist(1),
      ]);
      return r.exitCode == 0 ? r.stdout.toString() : null;
    } catch (_) {
      return null;
    }
  }

  /// Startet den Mini-Kalender neu: Es darf immer nur einer laufen, deshalb startet der neue erst,
  /// wenn dieser beendet ist.
  static Future<void> restartMiniCalendar() async {
    try {
      await Process.start('sh', ['-c', 'sleep 1; exec "\$0" --widget', selfPath],
          mode: ProcessStartMode.detached);
    } catch (e) {
      debugPrint('Neustart fehlgeschlagen: $e');
    }
  }

  static Future<void> _start(List<String> args) async {
    // Über das Fenster starten: so darf das neue Fenster nach vorne (sonst öffnet KDE es dahinter).
    try {
      final ok = await _channel.invokeMethod<bool>('launch', [selfPath, ...args]);
      if (ok == true) return;
    } catch (_) {
      // Ältere Fensterhülle ohne „launch“: wie bisher starten.
    }
    try {
      await Process.start(selfPath, args, mode: ProcessStartMode.detached);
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
        'Exec="$selfPath" --widget\n'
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
    final next = applyKwinRule(old, on ? ruleKeepingPosition(old) : null);
    if (next == old) return;
    await f.parent.create(recursive: true);
    await f.writeAsString(next);
    await _reconfigureKwin();
  }

  /// Ältere Versionen ließen KWin die Größe merken; dann blieb der Mini-Kalender festgemacht immer gleich groß.
  /// Ist er festgemacht, wird die Regel auf den aktuellen Stand gebracht (die gemerkte Position bleibt).
  static Future<void> updatePinRule() async {
    if (pinned) await setPinned(true);
  }

  /// Unsere Regel, dabei bleibt eine von KWin gemerkte Position erhalten.
  static Map<String, String> ruleKeepingPosition(String content) {
    final position = kwinRuleSection(content)['position'];
    return {...pinRule, if (position != null && position.isNotEmpty) 'position': position};
  }

  /// Regel für KWin. 2 = erzwingen, 4 = merken (die Position bleibt nach dem Neustart).
  /// Die Größe merkt sich der Mini-Kalender selbst (~/.config/ideenablage/minikalender.ini).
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

/// KWin-Skript, das das Fenster mit dieser Klasse aktiviert (Plasma 6 und Plasma 5).
String kwinRaiseScript(String windowClass) => '''
(function () {
  var cls = ${jsonEncode(windowClass)};
  var list = workspace.windowList ? workspace.windowList() : workspace.clientList();
  for (var i = 0; i < list.length; i++) {
    var w = list[i];
    if (String(w.resourceClass) === cls || String(w.resourceName) === cls) {
      if (w.minimized) w.minimized = false;
      if (workspace.activeWindow !== undefined) workspace.activeWindow = w;
      else workspace.activeClient = w;
    }
  }
})();
''';

/// Einträge unseres Abschnitts in kwinrulesrc (leer, wenn es ihn nicht gibt).
Map<String, String> kwinRuleSection(String content, {String id = LinuxDesktop.ruleId}) {
  final out = <String, String>{};
  var inside = false;
  for (final line in content.split('\n')) {
    final t = line.trim();
    final m = RegExp(r'^\[(.+)\]$').firstMatch(t);
    if (m != null) {
      inside = m.group(1) == id;
      continue;
    }
    if (!inside) continue;
    final i = t.indexOf('=');
    if (i > 0) out[t.substring(0, i)] = t.substring(i + 1);
  }
  return out;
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

/// Startmenü-Eintrag für die AppImage unter [path] (App oder Mini-Kalender).
String appImageDesktopEntry(String path, {required bool widget}) => '[Desktop Entry]\n'
    'Type=Application\n'
    'Name=${widget ? 'Ideenablage Mini-Kalender' : 'Ideenablage'}\n'
    'Comment=${widget ? 'Kalenderübersicht, die auf dem Desktop offen bleibt' : 'Ideen, Storyboards, Welten und Kalender\nComment[en]=Ideas, storyboards, worlds and calendar'}\n'
    'Exec="$path"${widget ? ' --widget' : ''}\n'
    'Icon=ideenablage\n'
    'Categories=Office;Calendar;\n'
    'StartupWMClass=${widget ? LinuxDesktop.widgetClass : 'de.ideenablage.ideenablage'}\n'
    'X-AppImage-Integrate=false\n';
