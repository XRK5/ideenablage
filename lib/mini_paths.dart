import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Ordnername der großen App unter ~/.local/share (APPLICATION_ID in linux/CMakeLists.txt).
const mainAppId = 'de.ideenablage.ideenablage';

/// Der Mini-Kalender läuft unter eigener Kennung (damit nur einer gleichzeitig offen ist) und bekäme
/// so einen eigenen Einstellungsordner: andere Sprache, keine abonnierten Kalender, keine Änderungsmeldung
/// der großen App. Deshalb liest er Einstellungen und Zwischenspeicher aus dem Ordner der großen App.
class MainAppPaths extends PathProviderLinux {
  @override
  Future<String?> getApplicationSupportPath() async {
    final own = await super.getApplicationSupportPath();
    if (own == null) return null;
    final dir = Directory(p.join(p.dirname(own), mainAppId));
    await dir.create(recursive: true);
    return dir.path;
  }
}

/// Vor dem ersten Zugriff auf Einstellungen oder Ordner aufrufen (nur Mini-Kalender unter Linux).
void useMainAppPaths() {
  if (!Platform.isLinux) return;
  final paths = MainAppPaths();
  PathProviderPlatform.instance = paths;
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferencesStorePlatform.instance = SharedPreferencesLinux()..pathProvider = paths;
}
