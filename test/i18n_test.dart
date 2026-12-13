import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/holiday_region.dart';
import 'package:ideenablage/i18n.dart';

/// Alle `tr('…')`-Texte im Code (einfache Literale, wie sie im Projekt stehen).
Set<String> _keysInCode() {
  final re = RegExp(r"""\btr\(\s*'((?:[^'\\]|\\.)*)'""");
  final keys = <String>{};
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    for (final m in re.allMatches(f.readAsStringSync())) {
      keys.add(m.group(1)!.replaceAll(r"\'", "'").replaceAll(r'\n', '\n').replaceAll(r'\$', r'$').replaceAll(r'\\', r'\'));
    }
  }
  return keys;
}

void main() {
  final en = Map<String, String>.from(jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map);

  tearDown(() => I18n.useTable('de', const {}));

  test('Jeder Text im Code hat eine englische Übersetzung', () {
    final missing = _keysInCode().where((k) => !en.containsKey(k)).toList();
    expect(missing, isEmpty);
  });

  test('Übersetzungen behalten alle Platzhalter', () {
    final ph = RegExp(r'\{(\w+)\}');
    for (final e in en.entries) {
      final a = ph.allMatches(e.key).map((m) => m.group(1)).toSet();
      final b = ph.allMatches(e.value).map((m) => m.group(1)).toSet();
      expect(b, a, reason: e.key);
    }
  });

  test('tr setzt Platzhalter ein und fällt auf Deutsch zurück', () {
    I18n.useTable('en', {'{n} Ideen': '{n} ideas'});
    expect(tr('{n} Ideen', {'n': 3}), '3 ideas');
    expect(tr('Unbekannt {x}', {'x': 1}), 'Unbekannt 1');
    expect(countLabel(1, tr('1 Idee'), tr('{n} Ideen')), '1 Idee');
    expect(countLabel(4, tr('1 Idee'), tr('{n} Ideen')), '4 ideas');
  });

  group('Feiertage', () {
    test('USA 2027: 11 Feiertage plus Ersatztage', () {
      final h = usHolidays(2027);
      String at(int m, int d) => h.where((x) => x.date == DateTime(2027, m, d)).map((x) => x.name).join();
      expect(at(1, 18), 'Martin Luther King Jr. Day');
      expect(at(5, 31), 'Memorial Day');
      expect(at(11, 25), 'Thanksgiving Day');
      // 4.7.2027 ist ein Sonntag → frei am Montag 5.7.
      expect(at(7, 5), contains('Independence Day'));
      // 25.12.2027 ist ein Samstag → frei am Freitag 24.12.
      expect(at(12, 24), contains('Christmas Day'));
      // Neujahr 2028 ist ein Samstag → Ersatztag 31.12.2027.
      expect(at(12, 31), contains("New Year's Day"));
      expect(h.where((x) => x.official).length, 11 + 1);
    });

    test('Region speichern und lesen', () {
      for (final s in ['DE-NW', 'US', 'none', 'OH:AT', 'OH:CH:CH-ZH']) {
        expect(HolidayRegion.parse(s).toString(), s);
      }
      expect(HolidayRegion.parse('OH:CH:CH-ZH').short, 'CH-ZH');
      expect(HolidayRegion.defaultFor(country: 'DE', language: 'de'), 'DE-NW');
      expect(HolidayRegion.defaultFor(country: 'US', language: 'en'), 'US');
      expect(HolidayRegion.defaultFor(country: 'AT', language: 'de'), 'US');
    });

    test('OpenHolidays-Antwort: landesweit und Region', () {
      const body = '''[
        {"startDate":"2027-01-01","endDate":"2027-01-01","name":[{"language":"DE","text":"Neujahr"},{"language":"EN","text":"New Year"}],"nationwide":true},
        {"startDate":"2027-03-19","endDate":"2027-03-19","name":[{"language":"DE","text":"Josef"}],"nationwide":false,
         "subdivisions":[{"code":"AT-ST","shortName":"ST"}]}
      ]''';
      expect(parsePublicHolidays(body, 'en', '').map((h) => h.name), ['New Year']);
      expect(parsePublicHolidays(body, 'de', 'AT-ST').map((h) => h.name), ['Neujahr', 'Josef']);
      expect(parsePublicHolidays(body, 'de', 'AT-WI').length, 1);
      final c = parseCountries('[{"isoCode":"AT","name":[{"language":"EN","text":"Austria"}]}]', 'de');
      expect(c.single.name, 'Austria');
    });
  });
}
