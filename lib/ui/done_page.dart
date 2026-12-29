import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../dates.dart';
import '../main.dart';
import '../store.dart';
import 'board.dart';
import 'calendar.dart';
import 'done_stats_view.dart';
import 'event_dialog.dart';
import 'shell.dart' show SettingsGear;
import 'theme.dart';
import '../i18n.dart';

enum _DoneFilter { all, ideas, events }

/// Übersicht „Erledigt“: was wann abgehakt wurde, nach Tagen gruppiert.
class DonePage extends StatefulWidget {
  const DonePage({super.key});

  @override
  State<DonePage> createState() => _DonePageState();
}

class _DonePageState extends State<DonePage> {
  _DoneFilter filter = _DoneFilter.all;

  /// Zweite Seite: Statistik statt Liste.
  bool stats = false;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final all = store.doneItems;
    final items = all.where(
      (d) => switch (filter) {
        _DoneFilter.all => true,
        _DoneFilter.ideas => d.entry != null,
        _DoneFilter.events => d.entry == null,
      },
    );

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = addDays(today, 1 - today.weekday);
    final thisWeek = all.where((d) => !d.doneAt.isBefore(weekStart)).length;

    // Nach Tag gruppieren (Liste ist schon nach Zeit sortiert, Neuestes zuerst).
    final groups = <DateTime, List<DoneItem>>{};
    for (final d in items) {
      groups.putIfAbsent(DateTime(d.doneAt.year, d.doneAt.month, d.doneAt.day), () => []).add(d);
    }

    return Scaffold(
      backgroundColor: p.ground,
      body: ListView(
        padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 48),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Erledigt'),
                  style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink),
                ),
              ),
              const SettingsGear(),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            all.isEmpty
                ? tr('Hier landet alles, was du abhakst.')
                : tr('Diese Woche {thisWeek} erledigt, insgesamt {0}.', {'thisWeek': thisWeek, '0': all.length}),
            style: TextStyle(fontSize: 14, color: p.muted),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, icon: const Icon(Icons.list, size: 18), label: Text(tr('Liste'))),
                ButtonSegment(value: true, icon: const Icon(Icons.bar_chart, size: 18), label: Text(tr('Statistik'))),
              ],
              selected: {stats},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => stats = v.first),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final (f, label) in [
                (_DoneFilter.all, tr('Alles')),
                (_DoneFilter.ideas, tr('Ideen')),
                (_DoneFilter.events, tr('Termine')),
              ])
                ChoiceChip(label: Text(label), selected: filter == f, onSelected: (_) => setState(() => filter = f)),
            ],
          ),
          const SizedBox(height: 16),
          if (stats)
            DoneStatsView(items: items.toList(), showIdeaTime: filter != _DoneFilter.events)
          else if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                tr('Noch nichts abgehakt. Haken setzt du an Ideen und Terminen.'),
                style: TextStyle(fontSize: 14, color: p.muted),
              ),
            ),
          if (!stats)
            for (final g in groups.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                child: Text(
                  _dayLabel(g.key, today),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.muted),
                ),
              ),
              Card(
                child: Column(
                  children: [
                    for (final (i, d) in g.value.indexed) ...[
                      if (i > 0) Divider(height: 1, color: p.line),
                      _DoneRow(item: d),
                    ],
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  String _dayLabel(DateTime day, DateTime today) {
    final diff = daysBetween(day, today);
    if (diff == 0) return tr('Heute');
    if (diff == 1) return tr('Gestern');
    if (day.year == today.year) return DateFormat(tr('EEEE, d. MMMM')).format(day);
    return DateFormat(tr('EEEE, d. MMMM yyyy')).format(day);
  }
}

class _DoneRow extends StatelessWidget {
  const _DoneRow({required this.item});
  final DoneItem item;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final d = item;
    final String kind;
    final Color color;
    if (d.entry != null) {
      final cat = store.category(d.entry!.categoryId);
      kind = cat == null ? tr('Idee') : tr('Idee · {0}', {'0': cat.name});
      color = cat == null ? p.kind(DayItemKind.idea) : p.category(cat.color);
    } else if (d.event != null) {
      kind = tr('Termin am {0}', {'0': _date(d.occurrence ?? d.event!.start, d.event!.allDay)});
      color = p.kind(DayItemKind.event);
    } else {
      final x = d.external!;
      kind = tr('{0} · Termin am {1}', {
        '0': x.feedName.isEmpty ? tr('Abonniert') : x.feedName,
        '1': _date(x.start, x.allDay),
      });
      color = p.external;
    }

    return InkWell(
      onTap: () {
        if (d.entry != null) {
          openEntry(context, d.entry!);
        } else if (d.event != null) {
          showEventDialog(context, existing: d.event, occurrence: d.occurrence);
        }
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 34,
              decoration: BoxDecoration(color: color.withValues(alpha: .5), borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.muted,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: p.muted,
                    ),
                  ),
                  Text(
                    tr('{kind} · abgehakt um {0} Uhr', {'kind': kind, '0': DateFormat('HH:mm').format(d.doneAt)}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ],
              ),
            ),
            DoneCheck(
              done: true,
              onChanged: (_) {
                if (d.entry != null) {
                  store.setEntryDone(d.entry!, false);
                } else if (d.event != null) {
                  store.setEventDone(d.event!, false, on: d.occurrence);
                } else {
                  store.setExternalDoneByKey(d.external!.key, false);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime t, bool allDay) =>
      allDay ? DateFormat(tr('d.M.yyyy')).format(t) : DateFormat(tr('d.M.yyyy, HH:mm')).format(t);
}
