import 'dart:io';

/// Trägt die Kalenderdatei (siehe calendar_file.dart) in KDE ein und wieder aus. KDE verwaltet Kalender mit
/// seinem Dienst Akonadi: Jeder Kalender ist dort ein eigener „Agent“ mit eigenen Einstellungen.
class KdeCalendar {
  KdeCalendar._();
  static const _agent = 'akonadi_ical_resource';

  /// Trägt [path] als Kalender [name] ein, in KDE nur zum Lesen. false = KDE antwortet nicht.
  static Future<bool> add(String path, String name) async {
    final have = await _find(path);
    if (have == null) return false;
    if (have.isNotEmpty) return true;
    final id = _strings(await _manager('createAgentInstance', ['string:$_agent']))?.firstOrNull;
    if (id == null) return false;
    // Der neue Agent startet erst.
    for (var i = 0; i < 30 && await _settings(id, 'path') == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (await _settings(id, 'setPath', ['string:$path']) != null &&
        await _settings(id, 'setDisplayName', ['string:$name']) != null &&
        await _settings(id, 'setReadOnly', ['boolean:true']) != null &&
        await _settings(id, 'save') != null &&
        await _send('Agent.$id', '/', 'Agent.Control.reconfigure') != null) {
      return true;
    }
    await _manager('removeAgentInstance', ['string:$id']);
    return false;
  }

  static Future<void> remove(String path) async {
    for (final id in await _find(path) ?? const <String>[]) {
      await _manager('removeAgentInstance', ['string:$id']);
    }
  }

  /// Agenten, die [path] lesen. null = KDE antwortet nicht.
  static Future<List<String>?> _find(String path) async {
    final all = _strings(await _manager('agentInstances'));
    if (all == null) return null;
    return [
      for (final id in all)
        if (id.startsWith(_agent) && (_strings(await _settings(id, 'path')) ?? const []).any((x) => x.replaceFirst('file://', '') == path)) id,
    ];
  }

  static Future<String?> _manager(String method, [List<String> args = const []]) =>
      _send('Control', '/AgentManager', 'AgentManager.$method', args);

  static Future<String?> _settings(String id, String method, [List<String> args = const []]) =>
      _send('Resource.$id', '/Settings', 'org.kde.Akonadi.ICal.Settings.$method', args);

  /// Antwort auf einen D-Bus-Aufruf, null bei Fehler.
  static Future<String?> _send(String to, String object, String method, [List<String> args = const []]) async {
    const akonadi = 'org.freedesktop.Akonadi';
    try {
      final r = await Process.run('dbus-send', [
        '--session', '--print-reply', '--reply-timeout=10000', '--dest=$akonadi.$to', object, //
        method.startsWith('org.') ? method : '$akonadi.$method', ...args,
      ]);
      return r.exitCode == 0 ? r.stdout.toString() : null;
    } catch (_) {
      return null;
    }
  }

  static List<String>? _strings(String? reply) =>
      reply == null ? null : [for (final m in RegExp(r'^\s*string "(.*)"$', multiLine: true).allMatches(reply)) m[1]!];
}
