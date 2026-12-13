import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show rootBundle;

/// Übersetzungen der App.
///
/// Im Code steht der deutsche Text, z. B. `tr('Neue Idee')`. Für jede weitere Sprache gibt es eine Datei
/// `assets/i18n/<sprache>.json`, die deutschen Text auf den übersetzten abbildet. Platzhalter stehen in
/// geschweiften Klammern: `tr('{n} Ideen', {'n': 3})`. Fehlt eine Übersetzung, erscheint der deutsche Text.
/// So kann jemand eine neue Sprache hinzufügen, ohne zu programmieren: Datei kopieren und rechts übersetzen.
class I18n {
  I18n._();

  /// Sprachen, die die App kennt (Code → Name in der Sprache selbst).
  static const languages = {'de': 'Deutsch', 'en': 'English'};

  static String _lang = 'de';
  static Map<String, String> _table = const {};

  /// Aktuelle Sprache, z. B. `de` oder `en`.
  static String get lang => _lang;

  /// Gebietsschema für Datumsformate, z. B. `de_DE` oder `en_US`.
  static String get locale => _lang == 'de' ? 'de_DE' : 'en_US';

  /// Sprache des Systems, wenn die App sie kennt, sonst Englisch.
  static String get systemLanguage {
    final code = PlatformDispatcher.instance.locale.languageCode;
    return languages.containsKey(code) ? code : 'en';
  }

  /// Land des Systems (z. B. `DE`, `US`), leer wenn unbekannt.
  static String get systemCountry => PlatformDispatcher.instance.locale.countryCode ?? '';

  /// Lädt die Sprache [code] (`null` = Sprache des Systems).
  static Future<void> load(String? code) async {
    final lang = code ?? systemLanguage;
    _lang = languages.containsKey(lang) ? lang : 'en';
    if (_lang == 'de') {
      _table = const {};
      return;
    }
    try {
      final raw = await rootBundle.loadString('assets/i18n/$_lang.json');
      _table = Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      _table = const {};
    }
  }

  /// Für Tests: Übersetzungstabelle direkt setzen.
  static void useTable(String lang, Map<String, String> table) {
    _lang = lang;
    _table = table;
  }
}

/// Übersetzt den deutschen Text [de] in die aktuelle Sprache und setzt die Platzhalter aus [args] ein.
String tr(String de, [Map<String, Object?> args = const {}]) {
  var s = I18n._table[de];
  if (s == null || s.isEmpty) s = de;
  if (args.isEmpty) return s;
  return s.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
    final key = m.group(1)!;
    return args.containsKey(key) ? '${args[key]}' : m.group(0)!;
  });
}

/// Wählt Einzahl oder Mehrzahl: `countLabel(n, tr('1 Idee'), tr('{n} Ideen'))`.
String countLabel(int n, String one, String many) => n == 1 ? one : many.replaceAll('{n}', '$n');

/// Setzt [s] in Anführungszeichen der aktuellen Sprache („…“ bzw. “…”).
String quote(String s) => I18n.lang == 'de' ? '„$s“' : '“$s”';

/// Wie [tr], aber für kurze Wörter mit mehreren Bedeutungen: Der Schlüssel in der
/// Übersetzungsdatei ist `Zusammenhang|Text`, z. B. `Intervall|Alle` → „Every“.
String trc(String context, String de) {
  final s = I18n._table['$context|$de'];
  return s == null || s.isEmpty ? de : s;
}
