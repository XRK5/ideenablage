import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'holidays.dart';
import 'i18n.dart';

/// Woher die Feiertage kommen. Gespeichert als Text:
///   `DE-NW`        Deutschland, Bundesland (offline berechnet)
///   `US`           USA, bundesweite Feiertage (offline berechnet)
///   `none`         keine Feiertage
///   `OH:AT`        anderes Land über OpenHolidays (einmal im Jahr geladen)
///   `OH:AT:AT-WI`  … mit Region
class HolidayRegion {
  const HolidayRegion._(this.kind, this.country, this.subdivision);

  factory HolidayRegion.parse(String s) {
    if (s == 'none') return const HolidayRegion._('none', '', '');
    if (s == 'US') return const HolidayRegion._('US', 'US', '');
    if (s.startsWith('DE-')) return HolidayRegion._('DE', 'DE', s.substring(3));
    if (s.startsWith('OH:')) {
      final parts = s.substring(3).split(':');
      return HolidayRegion._('OH', parts[0], parts.length > 1 ? parts[1] : '');
    }
    return const HolidayRegion._('DE', 'DE', 'NW');
  }

  /// Standard nach Land des Systems: Deutschland (NRW) bei deutschem System, sonst USA.
  static String defaultFor({required String country, required String language}) =>
      country == 'DE' || (country.isEmpty && language == 'de') ? 'DE-NW' : 'US';

  final String kind; // DE, US, OH, none
  final String country;
  final String subdivision;

  bool get isOnline => kind == 'OH';

  /// Kurzer Name für die Legende im Kalender, z. B. „NW“, „US“, „AT-WI“.
  String get short => switch (kind) {
        'DE' => subdivision,
        'US' => 'US',
        'OH' => subdivision.isEmpty ? country : subdivision,
        _ => '',
      };

  @override
  String toString() => switch (kind) {
        'none' => 'none',
        'US' => 'US',
        'DE' => 'DE-$subdivision',
        _ => subdivision.isEmpty ? 'OH:$country' : 'OH:$country:$subdivision',
      };
}

// ---- USA ----

DateTime _nthWeekday(int year, int month, int weekday, int n) {
  var d = DateTime(year, month, 1);
  while (d.weekday != weekday) {
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return DateTime(d.year, d.month, d.day + 7 * (n - 1));
}

DateTime _lastWeekday(int year, int month, int weekday) {
  var d = DateTime(year, month + 1, 0);
  while (d.weekday != weekday) {
    d = DateTime(d.year, d.month, d.day - 1);
  }
  return d;
}

/// Die 11 bundesweiten Feiertage der USA. Fällt einer auf ein Wochenende, gibt es zusätzlich
/// den freien Ersatztag (Samstag → Freitag davor, Sonntag → Montag danach).
List<Holiday> usHolidays(int year) {
  final fixed = <Holiday>[
    Holiday(DateTime(year, 1, 1), "New Year's Day"),
    Holiday(_nthWeekday(year, 1, DateTime.monday, 3), 'Martin Luther King Jr. Day'),
    Holiday(_nthWeekday(year, 2, DateTime.monday, 3), "Washington's Birthday"),
    Holiday(_lastWeekday(year, 5, DateTime.monday), 'Memorial Day'),
    if (year >= 2021) Holiday(DateTime(year, 6, 19), 'Juneteenth'),
    Holiday(DateTime(year, 7, 4), 'Independence Day'),
    Holiday(_nthWeekday(year, 9, DateTime.monday, 1), 'Labor Day'),
    Holiday(_nthWeekday(year, 10, DateTime.monday, 2), 'Columbus Day'),
    Holiday(DateTime(year, 11, 11), 'Veterans Day'),
    Holiday(_nthWeekday(year, 11, DateTime.thursday, 4), 'Thanksgiving Day'),
    Holiday(DateTime(year, 12, 25), 'Christmas Day'),
  ];
  final out = <Holiday>[];
  for (final h in fixed) {
    final wd = h.date.weekday;
    if (wd == DateTime.saturday || wd == DateTime.sunday) {
      out.add(Holiday(h.date, h.name, official: false));
      final obs = DateTime(h.date.year, h.date.month, h.date.day + (wd == DateTime.saturday ? -1 : 1));
      // Neujahr am Samstag: der Ersatztag fällt auf den 31.12. des Vorjahres und gehört dorthin.
      if (obs.year == year) out.add(Holiday(obs, tr('{0} (Ersatztag)', {'0': h.name})));
    } else {
      out.add(h);
    }
  }
  // Ersatztag für Neujahr des Folgejahres (31.12. dieses Jahres).
  final nextNewYear = DateTime(year + 1, 1, 1);
  if (nextNewYear.weekday == DateTime.saturday) {
    out.add(Holiday(DateTime(year, 12, 31), tr('{0} (Ersatztag)', {'0': "New Year's Day"})));
  }
  out.sort((a, b) => a.date.compareTo(b.date));
  return out;
}

// ---- OpenHolidays (https://www.openholidaysapi.org, freie Daten, vor allem Europa) ----

const openHolidaysBase = 'https://openholidaysapi.org';

String _pick(dynamic names, String lang) {
  if (names is! List || names.isEmpty) return '';
  for (final n in names) {
    if (n is Map && '${n['language']}'.toLowerCase() == lang) return '${n['text']}';
  }
  for (final n in names) {
    if (n is Map && '${n['language']}'.toLowerCase() == 'en') return '${n['text']}';
  }
  final first = names.first;
  return first is Map ? '${first['text']}' : '';
}

/// Land oder Region aus OpenHolidays (Code + Name in der App-Sprache).
class OhPlace {
  OhPlace(this.code, this.name);
  final String code;
  final String name;
}

/// Länder aus der JSON-Antwort von `/Countries`.
List<OhPlace> parseCountries(String body, String lang) {
  final list = jsonDecode(body) as List;
  return [
    for (final c in list)
      if (c is Map && c['isoCode'] != null) OhPlace('${c['isoCode']}', _pick(c['name'], lang)),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// Oberste Regionen aus der JSON-Antwort von `/Subdivisions`.
List<OhPlace> parseSubdivisions(String body, String lang) {
  final list = jsonDecode(body) as List;
  return [
    for (final s in list)
      if (s is Map && s['code'] != null) OhPlace('${s['code']}', _pick(s['name'], lang)),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// Feiertage aus der JSON-Antwort von `/PublicHolidays`. Mit [subdivision] zählen landesweite
/// Feiertage und die dieser Region; ohne nur die landesweiten.
List<Holiday> parsePublicHolidays(String body, String lang, String subdivision) {
  final list = jsonDecode(body) as List;
  final out = <Holiday>[];
  for (final h in list) {
    if (h is! Map) continue;
    final nationwide = h['nationwide'] == true;
    if (!nationwide) {
      if (subdivision.isEmpty) continue;
      final subs = (h['subdivisions'] as List? ?? const [])
          .whereType<Map>()
          .map((s) => '${s['code']}')
          .toList();
      if (!subs.any((c) => c == subdivision || c.startsWith('$subdivision-'))) continue;
    }
    final start = DateTime.tryParse('${h['startDate']}');
    if (start == null) continue;
    final end = DateTime.tryParse('${h['endDate']}') ?? start;
    final name = _pick(h['name'], lang);
    for (var d = DateTime(start.year, start.month, start.day);
        !d.isAfter(end);
        d = DateTime(d.year, d.month, d.day + 1)) {
      out.add(Holiday(d, name));
    }
  }
  out.sort((a, b) => a.date.compareTo(b.date));
  return out;
}

/// Lädt Länder, Regionen und Feiertage von OpenHolidays und hebt sie im [cacheDir] auf.
/// Feiertage eines Jahres werden höchstens alle 30 Tage neu geladen.
class OpenHolidaysClient {
  OpenHolidaysClient(this.cacheDir, {http.Client? client}) : _client = client ?? http.Client();
  final Directory cacheDir;
  final http.Client _client;

  Future<String> _get(String path, Map<String, String> query, String cacheName, {Duration maxAge = const Duration(days: 30)}) async {
    final f = File(p.join(cacheDir.path, 'openholidays', cacheName));
    if (await f.exists() && DateTime.now().difference(await f.lastModified()) < maxAge) {
      return f.readAsString();
    }
    try {
      final res = await _client
          .get(Uri.parse('$openHolidaysBase$path').replace(queryParameters: query), headers: {'accept': 'text/json'})
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final body = utf8.decode(res.bodyBytes);
      await f.parent.create(recursive: true);
      await f.writeAsString(body);
      return body;
    } catch (_) {
      // Offline: lieber alte Daten als gar keine.
      if (await f.exists()) return f.readAsString();
      rethrow;
    }
  }

  Future<List<OhPlace>> countries(String lang) async =>
      parseCountries(await _get('/Countries', {'languageIsoCode': lang.toUpperCase()}, 'countries-$lang.json'), lang);

  Future<List<OhPlace>> subdivisions(String country, String lang) async => parseSubdivisions(
      await _get('/Subdivisions', {'countryIsoCode': country, 'languageIsoCode': lang.toUpperCase()}, 'sub-$country-$lang.json'),
      lang);

  Future<List<Holiday>> holidays(String country, String subdivision, int year, String lang) async => parsePublicHolidays(
      await _get(
        '/PublicHolidays',
        {
          'countryIsoCode': country,
          'languageIsoCode': lang.toUpperCase(),
          'validFrom': '$year-01-01',
          'validTo': '$year-12-31',
        },
        'ph-$country-$year-$lang.json',
      ),
      lang,
      subdivision);
}
