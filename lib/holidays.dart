import 'i18n.dart';
// Gesetzliche Feiertage aller Bundesländer, offline berechnet.

class Holiday {
  const Holiday(this.date, this.name, {this.official = true});
  final DateTime date;
  final String name;

  /// false = Gedenktag ohne Arbeitsfrei (z. B. Heiligabend), wie bei Google.
  final bool official;
}

final bundeslaender = <String, String>{
  'BW': tr('Baden-Württemberg'),
  'BY': tr('Bayern'),
  'BE': tr('Berlin'),
  'BB': tr('Brandenburg'),
  'HB': tr('Bremen'),
  'HH': tr('Hamburg'),
  'HE': tr('Hessen'),
  'MV': tr('Mecklenburg-Vorpommern'),
  'NI': tr('Niedersachsen'),
  'NW': tr('Nordrhein-Westfalen'),
  'RP': tr('Rheinland-Pfalz'),
  'SL': tr('Saarland'),
  'SN': tr('Sachsen'),
  'ST': tr('Sachsen-Anhalt'),
  'SH': tr('Schleswig-Holstein'),
  'TH': tr('Thüringen'),
};

DateTime easterSunday(int year) {
  // Gaußsche Osterformel (anonymer gregorianischer Algorithmus)
  final a = year % 19;
  final b = year ~/ 100;
  final c = year % 100;
  final d = b ~/ 4;
  final e = b % 4;
  final f = (b + 8) ~/ 25;
  final g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4;
  final k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31;
  final day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime(year, month, day);
}

List<Holiday> holidaysFor(int year, String state) {
  final e = easterSunday(year);
  DateTime ed(int offset) => DateTime(e.year, e.month, e.day + offset);
  bool inS(List<String> s) => s.contains(state);

  final list = <Holiday>[
    Holiday(DateTime(year, 1, 1), tr('Neujahr')),
    if (inS(['BW', 'BY', 'ST'])) Holiday(DateTime(year, 1, 6), tr('Heilige Drei Könige')),
    if (inS(['BE']) && year >= 2019 || inS(['MV']) && year >= 2023)
      Holiday(DateTime(year, 3, 8), tr('Internationaler Frauentag')),
    Holiday(ed(-2), tr('Karfreitag')),
    if (inS(['BB'])) Holiday(e, tr('Ostersonntag')),
    Holiday(ed(1), tr('Ostermontag')),
    Holiday(DateTime(year, 5, 1), tr('Tag der Arbeit')),
    Holiday(ed(39), tr('Christi Himmelfahrt')),
    if (inS(['BB'])) Holiday(ed(49), tr('Pfingstsonntag')),
    Holiday(ed(50), tr('Pfingstmontag')),
    if (inS(['BW', 'BY', 'HE', 'NW', 'RP', 'SL'])) Holiday(ed(60), tr('Fronleichnam')),
    if (inS(['SL'])) Holiday(DateTime(year, 8, 15), tr('Mariä Himmelfahrt')),
    if (inS(['TH']) && year >= 2019) Holiday(DateTime(year, 9, 20), tr('Weltkindertag')),
    Holiday(DateTime(year, 10, 3), tr('Tag der Deutschen Einheit')),
    if (inS(['BB', 'MV', 'SN', 'ST', 'TH']) || inS(['HB', 'HH', 'NI', 'SH']) && year >= 2018)
      Holiday(DateTime(year, 10, 31), tr('Reformationstag')),
    if (inS(['BW', 'BY', 'NW', 'RP', 'SL'])) Holiday(DateTime(year, 11, 1), tr('Allerheiligen')),
    if (inS(['SN'])) Holiday(_bussUndBettag(year), tr('Buß- und Bettag')),
    Holiday(DateTime(year, 12, 25), tr('1. Weihnachtstag')),
    Holiday(DateTime(year, 12, 26), tr('2. Weihnachtstag')),
    // Gedenktage, wie sie auch Google Kalender anzeigt
    Holiday(DateTime(year, 12, 24), tr('Heiligabend'), official: false),
    Holiday(DateTime(year, 12, 31), tr('Silvester'), official: false),
  ];
  return list;
}

DateTime _bussUndBettag(int year) {
  // Mittwoch vor dem 23. November
  var d = DateTime(year, 11, 22);
  while (d.weekday != DateTime.wednesday) {
    d = DateTime(d.year, d.month, d.day - 1);
  }
  return d;
}
