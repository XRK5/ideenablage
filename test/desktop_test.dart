import 'package:flutter_test/flutter_test.dart';
import 'package:ideenablage/linux_desktop.dart';
import 'package:ideenablage/sync/dropbox.dart';
import 'package:ideenablage/i18n.dart';
import 'package:ideenablage/ui/settings_page.dart' show formatBytes, formatPercent;

void main() {
  group('KDE-Fensterregel', () {
    test('wird in leere Datei geschrieben', () {
      final out = applyKwinRule('', LinuxDesktop.pinRule);
      expect(out, contains('[General]\ncount=1\nrules=ideenablage-minikalender\n'));
      expect(out, contains('[ideenablage-minikalender]\n'));
      expect(out, contains('wmclass=de.ideenablage.widget\n'));
      expect(out, contains(r'desktops=\0'));
    });

    test('andere Regeln bleiben erhalten, erneutes Festmachen doppelt nichts', () {
      const existing = '[General]\ncount=1\nrules=abc\n\n[abc]\nDescription=Firefox\nwmclass=firefox\n';
      final once = applyKwinRule(existing, LinuxDesktop.pinRule);
      final twice = applyKwinRule(once, LinuxDesktop.pinRule);
      expect(twice, once);
      expect(once, contains('count=2\nrules=abc,ideenablage-minikalender'));
      expect(once, contains('[abc]\nDescription=Firefox\nwmclass=firefox'));
    });

    test('Lösen entfernt nur unsere Regel', () {
      const existing = '[General]\ncount=1\nrules=abc\n\n[abc]\nwmclass=firefox\n';
      final pinned = applyKwinRule(existing, LinuxDesktop.pinRule);
      final removed = applyKwinRule(pinned, null);
      expect(removed, isNot(contains('ideenablage')));
      expect(removed, contains('count=1\nrules=abc'));
      expect(removed, contains('[abc]\nwmclass=firefox'));
    });
  });

  group('KDE-Regel aus älterer Version', () {
    test('Größe wird nicht mehr von KWin festgehalten, gemerkte Position bleibt', () {
      const old = '[General]\ncount=1\nrules=ideenablage-minikalender\n\n[ideenablage-minikalender]\n'
          'wmclass=de.ideenablage.widget\nposition=1500,80\npositionrule=4\nsize=380,560\nsizerule=4\n';
      final out = applyKwinRule(old, LinuxDesktop.ruleKeepingPosition(old));
      expect(out, isNot(contains('sizerule')));
      expect(out, isNot(contains('size=380')));
      expect(out, contains('position=1500,80'));
      expect(kwinRuleSection(out)['positionrule'], '4');
    });
  });

  group('Dropbox-Speicher', () {
    test('Einzelkonto', () {
      final s = SpaceUsage.fromApi({
        'used': 1073741824,
        'allocation': {'.tag': 'individual', 'allocated': 2147483648},
      });
      expect(s.freePercent, 50);
      expect(s.free, 1073741824);
    });

    test('Team-Konto nutzt Team-Werte', () {
      final s = SpaceUsage.fromApi({
        'used': 10,
        'allocation': {'.tag': 'team', 'used': 750, 'allocated': 1000},
      });
      expect(s.freePercent, 25);
    });

    test('ohne Größe kein Prozentwert', () {
      expect(SpaceUsage.fromApi({'used': 5, 'allocation': {'.tag': 'other'}}).freePercent, isNull);
    });

    test('Anzeige', () {
      expect(formatPercent(62.4), '62 %');
      expect(formatPercent(3.44), '3,4 %');
      expect(formatBytes(2147483648), '2 GB');
      expect(formatBytes(1288490189), '1,2 GB');
      expect(formatBytes(500), '500 Byte');
      // Fast alles frei: nicht als „100 %“ zeigen.
      expect(formatPercent(99.97), '99,9 %');
      expect(formatPercent(100), '100 %');
    });

    test('Anzeige auf Englisch: Punkt statt Komma', () {
      I18n.useTable('en', {'Byte': 'bytes'});
      addTearDown(() => I18n.useTable('de', const {}));
      expect(formatPercent(3.44), '3.4%');
      expect(formatPercent(99.97), '99.9%');
      expect(formatBytes(1288490189), '1.2 GB');
      expect(formatBytes(500), '500 bytes');
    });
  });

  test('KWin-Skript holt genau das Fenster mit dieser Klasse nach vorne', () {
    final js = kwinRaiseScript('de.ideenablage.widget');
    expect(js, contains('var cls = "de.ideenablage.widget";'));
    expect(js, contains('workspace.activeWindow = w'));
    expect(js, contains('workspace.clientList()'));
  });
}
