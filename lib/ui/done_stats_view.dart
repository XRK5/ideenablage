import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../done_stats.dart';
import '../i18n.dart';
import '../store.dart';
import 'theme.dart';

/// Zweite Seite unter „Erledigt“: Haken pro Tag, aktivste Zeiten, Serie und Ø Dauer bei Ideen.
class DoneStatsView extends StatelessWidget {
  const DoneStatsView({super.key, required this.items, required this.showIdeaTime});
  final List<DoneItem> items;
  final bool showIdeaTime;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final s = DoneStats.of(items, DateTime.now());
    final last30 = s.perDay.fold(0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TileGrid(
          children: [
            _StatTile(
              value: countLabel(s.currentStreak, tr('1 Tag'), tr('{n} Tage')),
              label: tr('Serie in Folge'),
              sub: tr('Längste: {0}', {'0': countLabel(s.longestStreak, tr('1 Tag'), tr('{n} Tage'))}),
            ),
            _StatTile(value: '$last30', label: tr('Erledigt in 30 Tagen')),
            if (showIdeaTime)
              _StatTile(
                value: s.avgIdeaTime == null ? '–' : durationLabel(s.avgIdeaTime!),
                label: tr('Ø von angelegt bis erledigt'),
                sub: s.ideaCount == 0
                    ? tr('Noch keine Idee erledigt')
                    : countLabel(s.ideaCount, tr('aus 1 Idee'), tr('aus {n} Ideen')),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _ChartCard(
          title: tr('Erledigt pro Tag'),
          note: tr('Letzte 30 Tage'),
          child: _DayBars(values: s.perDay),
        ),
        const SizedBox(height: 16),
        _ChartCard(
          title: tr('Aktivste Zeiten'),
          note: s.unknownTimes > 0
              ? countLabel(
                  s.unknownTimes,
                  tr('1 älterer Haken ohne Uhrzeit fehlt hier.'),
                  tr('{n} ältere Haken ohne Uhrzeit fehlen hier.'),
                )
              : tr('Wochentag und Uhrzeit, zu der du abgehakt hast'),
          child: _Heatmap(heat: s.heat),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              tr('Noch nichts abgehakt. Haken setzt du an Ideen und Terminen.'),
              style: TextStyle(fontSize: 14, color: p.muted),
            ),
          ),
      ],
    );
  }
}

/// „3 Std.“, „2 Tage“, „5 Wochen“ (gerundet).
String durationLabel(Duration d) {
  if (d.inHours < 1) return tr('{0} Min.', {'0': math.max(1, d.inMinutes)});
  if (d.inHours < 48) return countLabel(d.inHours, tr('1 Std.'), tr('{n} Std.'));
  final days = (d.inHours / 24).round();
  if (days < 60) return countLabel(days, tr('1 Tag'), tr('{n} Tage'));
  return countLabel((days / 7).round(), tr('1 Woche'), tr('{n} Wochen'));
}

/// Kacheln gleich breit über die ganze Breite: am Handy zwei, sonst drei pro Zeile. Eine Kachel allein
/// in der letzten Zeile nimmt die ganze Breite, Kacheln einer Zeile sind gleich hoch.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          const gap = 12.0;
          final cols = box.maxWidth < 600 ? 2 : 3;
          final rows = <List<Widget>>[
            for (var i = 0; i < children.length; i += cols) children.sublist(i, math.min(i + cols, children.length)),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (ri, row) in rows.indexed) ...[
                if (ri > 0) const SizedBox(height: gap),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, t) in row.indexed) ...[
                        if (i > 0) const SizedBox(width: gap),
                        Expanded(child: t),
                      ],
                      // Unvollständige Zeile mit mehreren Kacheln: Lücke füllen, damit alle gleich breit sind.
                      if (row.length > 1)
                        for (var k = row.length; k < cols; k++) ...[const SizedBox(width: gap), const Spacer()],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      );
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.value, required this.label, this.sub});
  final String value, label;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: p.ink),
          ),
          if (sub != null) Text(sub!, style: TextStyle(fontSize: 12, color: p.muted)),
        ],
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.note, required this.child});
  final String title, note;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.ink),
          ),
          Text(note, style: TextStyle(fontSize: 12, color: p.muted)),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// Säulen: ein Balken pro Tag, Tippen oder Zeigen nennt Datum und Anzahl.
class _DayBars extends StatelessWidget {
  const _DayBars({required this.values});
  final List<int> values;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final max = values.fold(0, math.max);
    final top = math.max(1, max);
    final today = DateTime.now();
    final fmt = DateFormat(tr('EEE, d. MMM'), I18n.locale);
    final short = DateFormat(tr('d.M.'), I18n.locale);
    DateTime dayAt(int i) => DateTime(today.year, today.month, today.day - (values.length - 1 - i));
    const height = 120.0;
    final axis = TextStyle(fontSize: 11, color: p.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 24,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('$top', style: axis),
                    Text('0', style: axis),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              for (final (i, v) in values.indexed)
                Expanded(
                  child: Tooltip(
                    message: '${fmt.format(dayAt(i))}: ${countLabel(v, tr('1 erledigt'), tr('{n} erledigt'))}',
                    triggerMode: TooltipTriggerMode.tap,
                    child: Container(
                      // Ganze Spalte als Trefferfläche, der Balken selbst sitzt unten.
                      color: Colors.transparent,
                      alignment: Alignment.bottomCenter,
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Container(
                        height: v == 0 ? 2 : math.max(4, height * v / top),
                        decoration: BoxDecoration(
                          color: v == 0 ? p.line : p.accent,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 30),
          child: Row(
            children: [
              Text(short.format(dayAt(0)), style: axis),
              const Spacer(),
              Text(short.format(dayAt(values.length ~/ 2)), style: axis),
              const Spacer(),
              Text(tr('Heute'), style: axis),
            ],
          ),
        ),
      ],
    );
  }
}

/// Raster Wochentag × Tageszeit: je dunkler, desto mehr wurde dann abgehakt.
class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.heat});
  final List<List<int>> heat;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final max = heat.expand((r) => r).fold(0, math.max);
    final axis = TextStyle(fontSize: 11, color: p.muted);
    // Montag bis Sonntag in der eingestellten Sprache.
    final names = [for (var i = 0; i < 7; i++) DateFormat('EEE', I18n.locale).format(DateTime(2024, 1, 1 + i))];
    String hours(int b) => '${(b * 3).toString().padLeft(2, '0')}–${(b * 3 + 3).toString().padLeft(2, '0')}';
    return Column(
      children: [
        for (var d = 0; d < 7; d++)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              children: [
                SizedBox(width: 30, child: Text(names[d], style: axis)),
                for (var b = 0; b < DoneStats.blocks; b++)
                  Expanded(
                    child: Tooltip(
                      message:
                          '${names[d]} ${tr('{0} Uhr', {'0': hours(b)})}: '
                          '${countLabel(heat[d][b], tr('1 erledigt'), tr('{n} erledigt'))}',
                      triggerMode: TooltipTriggerMode.tap,
                      child: Container(
                        height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          color: heat[d][b] == 0 || max == 0
                              ? p.line.withValues(alpha: .5)
                              : Color.lerp(p.accent.withValues(alpha: .18), p.accent, heat[d][b] / max),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 2),
        Row(
          children: [
            const SizedBox(width: 30),
            for (var b = 0; b < DoneStats.blocks; b++)
              Expanded(
                child: Text('${b * 3}', style: axis, textAlign: TextAlign.left),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(tr('weniger'), style: axis),
            const SizedBox(width: 6),
            for (final t in [0.0, .33, .66, 1.0])
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                decoration: BoxDecoration(
                  color: t == 0
                      ? p.line.withValues(alpha: .5)
                      : Color.lerp(p.accent.withValues(alpha: .18), p.accent, t),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            const SizedBox(width: 6),
            Text(tr('mehr'), style: axis),
          ],
        ),
      ],
    );
  }
}
