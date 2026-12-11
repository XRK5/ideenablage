import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/models.dart';
import 'package:ideenablage/ui/mini_calendar.dart' show dayLabelFrom;
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'de_DE';
    await initializeDateFormatting('de_DE');
  });

  group('Erledigt', () {
    test('Idee und Termin merken, wann sie abgehakt wurden', () {
      final at = DateTime(2026, 12, 11, 14, 30);
      final e = Entry.fromJson(Entry(id: 'e', categoryId: 'c', doneAt: at).toJson());
      expect(e.done, isTrue);
      expect(e.doneAt, at);
      expect(e.extra.containsKey('doneAt'), isFalse);
      final ev = CalEvent.fromJson(CalEvent(id: 't', title: 'T', start: at, doneAt: at).toJson());
      expect(ev.doneAt, at);
    });

    test('Alte Dateien ohne Feld sind nicht erledigt', () {
      expect(Entry.fromJson({'id': 'e', 'categoryId': 'c'}).done, isFalse);
      expect(CalEvent.fromJson({'id': 't', 'title': 'T', 'start': '2026-01-01T00:00:00Z'}).done, isFalse);
    });

    test('Google-Termin: Haken entfernen bleibt als Datei stehen', () {
      final d = ExternalDone(key: 'uid|2026-12-08', title: 'Sport', start: DateTime(2026, 12, 8), feedName: 'Google');
      final back = ExternalDone.fromJson(d.toJson())!;
      expect(back.key, 'uid|2026-12-08');
      expect(back.doneAt, isNull);
      expect(back.feedName, 'Google');
      expect(ExternalDone.fromJson({'title': 'ohne Schlüssel'}), isNull);
    });
  });

  test('Tag-Farbe wird gespeichert, Name bereinigt', () {
    final t = TagStyle.fromJson(TagStyle(name: 'orte', color: 0xFF0F766E).toJson())!;
    expect(t.color, 0xFF0F766E);
    expect(TagStyle.fromJson({'name': '#Orte ', 'color': 1})!.name, 'orte');
    expect(TagStyle.fromJson({'name': ''}), isNull);
  });

  group('Mini-Kalender „Demnächst“', () {
    test('vom echten Heute aus', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      expect(dayLabelFrom(today, today), 'Heute');
      expect(dayLabelFrom(today, today.add(const Duration(days: 1))), 'Morgen');
    });

    test('vom angeklickten Tag aus ist „Morgen“ der Tag danach', () {
      final now = DateTime.now();
      final picked = DateTime(now.year + 1, 3, 20);
      final label = dayLabelFrom(picked, DateTime(now.year + 1, 3, 21));
      expect(label, startsWith('Morgen · '));
      expect(label, endsWith('21. März'));
      expect(dayLabelFrom(picked, DateTime(now.year + 1, 3, 23)), isNot(contains('Morgen')));
    });
  });
}
