/// Rechnen mit Kalendertagen. Nie mit `Duration(days: …)`: An den Tagen der Zeitumstellung hat ein
/// Tag 23 oder 25 Stunden, sonst fehlt dort ein Tag oder Termine rutschen.
library;

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// [n] Kalendertage später (oder früher), Uhrzeit bleibt.
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n, d.hour, d.minute, d.second);

/// Kalendertage von [a] bis [b] (gleicher Tag = 0).
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
