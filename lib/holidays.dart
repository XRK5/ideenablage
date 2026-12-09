// Gesetzliche Feiertage aller Bundesländer, offline berechnet.

class Holiday {
  const Holiday(this.date, this.name, {this.official = true});
  final DateTime date;
  final String name;

  /// false = Gedenktag ohne Arbeitsfrei (z. B. Heiligabend), wie bei Google.
  final bool official;
}

const bundeslaender = <String, String>{
  'BW': 'Baden-Württemberg',
  'BY': 'Bayern',
  'BE': 'Berlin',
  'BB': 'Brandenburg',
  'HB': 'Bremen',
  'HH': 'Hamburg',
  'HE': 'Hessen',
  'MV': 'Mecklenburg-Vorpommern',
  'NI': 'Niedersachsen',
  'NW': 'Nordrhein-Westfalen',
  'RP': 'Rheinland-Pfalz',
  'SL': 'Saarland',
  'SN': 'Sachsen',
  'ST': 'Sachsen-Anhalt',
  'SH': 'Schleswig-Holstein',
  'TH': 'Thüringen',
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
    Holiday(DateTime(year, 1, 1), 'Neujahr'),
    if (inS(['BW', 'BY', 'ST'])) Holiday(DateTime(year, 1, 6), 'Heilige Drei Könige'),
    if (inS(['BE']) && year >= 2019 || inS(['MV']) && year >= 2023)
      Holiday(DateTime(year, 3, 8), 'Internationaler Frauentag'),
    Holiday(ed(-2), 'Karfreitag'),
    if (inS(['BB'])) Holiday(e, 'Ostersonntag'),
    Holiday(ed(1), 'Ostermontag'),
    Holiday(DateTime(year, 5, 1), 'Tag der Arbeit'),
    Holiday(ed(39), 'Christi Himmelfahrt'),
    if (inS(['BB'])) Holiday(ed(49), 'Pfingstsonntag'),
    Holiday(ed(50), 'Pfingstmontag'),
    if (inS(['BW', 'BY', 'HE', 'NW', 'RP', 'SL'])) Holiday(ed(60), 'Fronleichnam'),
    if (inS(['SL'])) Holiday(DateTime(year, 8, 15), 'Mariä Himmelfahrt'),
    if (inS(['TH']) && year >= 2019) Holiday(DateTime(year, 9, 20), 'Weltkindertag'),
    Holiday(DateTime(year, 10, 3), 'Tag der Deutschen Einheit'),
    if (inS(['BB', 'MV', 'SN', 'ST', 'TH']) || inS(['HB', 'HH', 'NI', 'SH']) && year >= 2018)
      Holiday(DateTime(year, 10, 31), 'Reformationstag'),
    if (inS(['BW', 'BY', 'NW', 'RP', 'SL'])) Holiday(DateTime(year, 11, 1), 'Allerheiligen'),
    if (inS(['SN'])) Holiday(_bussUndBettag(year), 'Buß- und Bettag'),
    Holiday(DateTime(year, 12, 25), '1. Weihnachtstag'),
    Holiday(DateTime(year, 12, 26), '2. Weihnachtstag'),
    // Gedenktage, wie sie auch Google Kalender anzeigt
    Holiday(DateTime(year, 12, 24), 'Heiligabend', official: false),
    Holiday(DateTime(year, 12, 31), 'Silvester', official: false),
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
