import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'board.dart';
import 'entry_page.dart';
import 'theme.dart';

/// Monatskalender mit Ideen, eigenen Terminen, Abos, Feiertagen und Erinnerungen.
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late DateTime month;
  late DateTime selected;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    month = DateTime(now.year, now.month);
    selected = DateTime(now.year, now.month, now.day);
    // Kalender geöffnet: abonnierte Kalender auffrischen, falls sie älter als 30 Minuten sind.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.of(context).refreshFeeds(ifOlderThan: AppStore.feedMaxAge);
    });
  }

  void _shift(int delta) => setState(() => month = DateTime(month.year, month.month + delta));

  void _today() {
    final now = DateTime.now();
    setState(() {
      month = DateTime(now.year, now.month);
      selected = DateTime(now.year, now.month, now.day);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 600;
    final sideBySide = width >= 1100;

    final header = Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          DateFormat('MMMM yyyy').format(month),
          style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (store.feeds.isNotEmpty)
              IconButton(
                tooltip: 'Abonnierte Kalender aktualisieren',
                onPressed: store.refreshing ? null : store.refreshFeeds,
                icon: store.refreshing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync),
              ),
            IconButton.outlined(
              tooltip: 'Vorheriger Monat',
              onPressed: () => _shift(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            const SizedBox(width: 6),
            OutlinedButton(onPressed: _today, child: const Text('Heute')),
            const SizedBox(width: 6),
            IconButton.outlined(
              tooltip: 'Nächster Monat',
              onPressed: () => _shift(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );

    final legend = Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        _legend(p, p.kind(DayItemKind.idea), 'Ideen'),
        _legend(p, p.kind(DayItemKind.event), 'Termine'),
        if (store.feeds.isNotEmpty) _legend(p, p.external, 'Abonniert'),
        _legend(p, p.holiday, 'Feiertage (${store.bundesland})'),
        _legend(p, p.reminder, 'Erinnerungen'),
      ],
    );

    final grid = _MonthGrid(
      month: month,
      selected: selected,
      compact: narrow,
      onPick: (d) => setState(() => selected = d),
    );
    final panel = _DayPanel(day: selected);

    return Scaffold(
      backgroundColor: p.ground,
      floatingActionButton: narrow
          ? FloatingActionButton(
              tooltip: 'Neuer Termin',
              onPressed: () => showEventDialog(context, day: selected),
              child: const Icon(Icons.add),
            )
          : null,
      body: ListView(
        padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 96),
        children: [
          header,
          const SizedBox(height: 12),
          legend,
          if (store.feedError != null) ...[
            const SizedBox(height: 8),
            Text(store.feedError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          if (sideBySide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: grid),
                const SizedBox(width: 24),
                SizedBox(width: 300, child: panel),
              ],
            )
          else ...[
            grid,
            const SizedBox(height: 16),
            panel,
          ],
        ],
      ),
    );
  }

  Widget _legend(Palette p, Color c, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 6),
      Text(label, style: TextStyle(fontSize: 13, color: p.muted)),
    ],
  );
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({required this.month, required this.selected, required this.onPick, required this.compact});
  final DateTime month;
  final DateTime selected;
  final ValueChanged<DateTime> onPick;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final first = DateTime(month.year, month.month, 1);
    final start = DateTime(first.year, first.month, 1 - (first.weekday - 1));
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((first.weekday - 1 + daysInMonth) / 7).ceil();
    final now = DateTime.now();
    const wd = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

    return Column(
      children: [
        Row(
          children: [
            for (final w in wd)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                  child: Text(
                    w,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted),
                  ),
                ),
              ),
          ],
        ),
        for (var w = 0; w < weeks; w++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Builder(
                        builder: (context) {
                          final d = DateTime(start.year, start.month, start.day + w * 7 + i);
                          final inMonth = d.month == month.month;
                          final items = store.itemsOn(d);
                          final isToday = d.year == now.year && d.month == now.month && d.day == now.day;
                          final isSel = d == selected;
                          final isHoliday = items.any((x) => x.kind == DayItemKind.holiday && x.official);
                          return _DayCell(
                            date: d,
                            items: items,
                            inMonth: inMonth,
                            isToday: isToday,
                            isSelected: isSel,
                            isHoliday: isHoliday,
                            compact: compact,
                            onTap: () => onPick(d),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.items,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.isHoliday,
    required this.compact,
    required this.onTap,
  });
  final DateTime date;
  final List<DayItem> items;
  final bool inMonth, isToday, isSelected, isHoliday, compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final bg = !inMonth ? p.out : (isHoliday ? p.holidayBg : p.card);
    return Semantics(
      button: true,
      label: '${DateFormat('d. MMMM').format(date)}, ${items.length} Einträge',
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: isSelected ? p.accent : p.line, width: isSelected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            height: compact ? 58 : 104,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: isToday ? BoxDecoration(color: p.accent, shape: BoxShape.circle) : null,
                    child: Text(
                      '${date.day}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isToday ? Colors.white : (inMonth ? p.ink : p.muted.withValues(alpha: .6)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (compact)
                    Wrap(
                      spacing: 3,
                      runSpacing: 3,
                      children: [
                        for (final it in items.take(6))
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: it.done ? p.muted.withValues(alpha: .45) : itemColor(p, it),
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    )
                  else ...[
                    for (final it in items.take(3)) _chip(p, it),
                    if (items.length > 3)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text('+${items.length - 3} weitere', style: TextStyle(fontSize: 11, color: p.muted)),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(Palette p, DayItem it) {
    final c = it.done ? p.muted : itemColor(p, it);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      width: double.infinity,
      decoration: BoxDecoration(color: c.withValues(alpha: .13), borderRadius: BorderRadius.circular(5)),
      child: Text(
        it.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
        style: TextStyle(
          fontSize: 11,
          color: c,
          height: 1.3,
          decoration: it.done ? TextDecoration.lineThrough : null,
          decorationColor: c,
        ),
      ),
    );
  }
}

/// Farbe eines Kalender-Eintrags (Abo-Termine in der Farbe ihres Kalenders).
Color itemColor(Palette p, DayItem it) =>
    it.kind == DayItemKind.external ? p.category(it.external!.feed.color) : p.kind(it.kind);

/// Runder Erledigt-Haken. Abgehakt: gefüllter Haken, sonst leerer Kreis.
class DoneCheck extends StatelessWidget {
  const DoneCheck({super.key, required this.done, required this.onChanged, this.size = 22});
  final bool done;
  final ValueChanged<bool> onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return IconButton(
      tooltip: done ? 'Haken entfernen' : 'Als erledigt abhaken',
      visualDensity: VisualDensity.compact,
      onPressed: () => onChanged(!done),
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          key: ValueKey(done),
          size: size,
          color: done ? p.kind(DayItemKind.event) : p.muted,
        ),
      ),
    );
  }
}

/// Mit einem Kalender-Eintrag (eigener oder Abo-Termin) verknüpfte Ideen.
List<Entry> linkedIdeas(AppStore store, DayItem it) {
  if (it.event != null) return store.entriesOfEvent(it.event!);
  if (it.external != null) return store.entriesOfExternal(it.external!);
  return const [];
}

class _DayPanel extends StatelessWidget {
  const _DayPanel({required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final items = store.itemsOn(day);
    final kindLabel = {
      DayItemKind.idea: 'Idee angelegt',
      DayItemKind.event: 'Termin',
      DayItemKind.external: 'Abonniert',
      DayItemKind.holiday: 'Feiertag',
      DayItemKind.reminder: 'Erinnerung',
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              DateFormat('EEEE, d. MMMM').format(day),
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: p.ink),
            ),
            const SizedBox(height: 12),
            if (items.isEmpty) Text('Nichts an diesem Tag.', style: TextStyle(fontSize: 14, color: p.muted)),
            for (final it in items)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  if (it.entry != null) {
                    openEntry(context, it.entry!);
                  } else if (it.event != null) {
                    showEventDialog(context, existing: it.event);
                  } else if (it.external != null && it.external!.key.isNotEmpty) {
                    showExternalEventDialog(context, it.external!);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 4,
                        height: 38,
                        decoration: BoxDecoration(
                          color: it.done ? p.muted.withValues(alpha: .5) : itemColor(p, it),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    it.label,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: it.done ? p.muted : p.ink,
                                      decoration: it.done ? TextDecoration.lineThrough : null,
                                      decorationColor: p.muted,
                                    ),
                                  ),
                                ),
                                if (linkedIdeas(store, it).isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 6),
                                    child: Tooltip(
                                      message: linkedIdeas(
                                        store,
                                        it,
                                      ).map((e) => e.title.isEmpty ? 'Ohne Titel' : e.title).join(', '),
                                      child: Icon(Icons.lightbulb_outline, size: 16, color: p.kind(DayItemKind.idea)),
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              [
                                if (it.time != null) '${DateFormat('HH:mm').format(it.time!)} Uhr',
                                it.kind == DayItemKind.external
                                    ? it.external!.feed.name
                                    : (it.kind == DayItemKind.holiday && !it.official
                                          ? 'Gedenktag'
                                          : kindLabel[it.kind]!),
                              ].join(' · '),
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ],
                        ),
                      ),
                      if (it.checkable) DoneCheck(done: it.done, onChanged: (v) => store.setItemDone(it, v)),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => showEventDialog(context, day: day),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Termin oder Erinnerung'),
            ),
          ],
        ),
      ),
    );
  }
}

const reminderOptions = <int?, String>{
  null: 'Keine Erinnerung',
  0: 'Zur Startzeit',
  15: '15 Minuten vorher',
  60: '1 Stunde vorher',
  1440: '1 Tag vorher',
};

/// Datum eines Termins als Text, z. B. „Fr., 12. Dez. 2026, 10:00 Uhr“.
String eventDateLabel(CalEvent ev) => dateLabel(ev.start, ev.allDay);

String dateLabel(DateTime start, bool allDay) =>
    allDay ? DateFormat('EE, d. MMM yyyy').format(start) : '${DateFormat('EE, d. MMM yyyy, HH:mm').format(start)} Uhr';

/// Ein Termin aus einem Abo (z. B. Google): nur ansehen und mit Ideen verknüpfen.
/// Die Verknüpfung wird in der Idee gespeichert.
Future<void> showExternalEventDialog(BuildContext context, ExternalEvent x) {
  return showDialog(
    context: context,
    builder: (ctx) {
      final store = AppScope.of(ctx);
      final p = Palette.of(ctx);
      final linked = store.entriesOfExternal(x);
      return AlertDialog(
        title: Text(x.title),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${dateLabel(x.start, x.allDay)} · ${x.feed.name}',
                  style: TextStyle(fontSize: 14, color: p.muted),
                ),
                const SizedBox(height: 16),
                Text(
                  'Verknüpfte Ideen',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
                ),
                const SizedBox(height: 4),
                if (linked.isEmpty) Text('Noch keine.', style: TextStyle(fontSize: 13, color: p.muted)),
                for (final e in linked)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.lightbulb_outline, size: 20, color: p.kind(DayItemKind.idea)),
                    title: Text(e.title.isEmpty ? 'Ohne Titel' : e.title, overflow: TextOverflow.ellipsis),
                    subtitle: Text(store.category(e.categoryId)?.name ?? '', overflow: TextOverflow.ellipsis),
                    onTap: () => openEntry(ctx, e),
                    trailing: IconButton(
                      tooltip: 'Verknüpfung entfernen',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => store.unlinkExternal(x.key, e),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_link, size: 18),
                    label: const Text('Idee verknüpfen'),
                    onPressed: () async {
                      final e = await showDialog<Entry>(
                        context: ctx,
                        builder: (_) => EntryPicker(exclude: linked.map((e) => e.id).toSet()),
                      );
                      if (e != null) await store.linkExternal(x, e);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Schließen'))],
      );
    },
  );
}

/// Dialog für einen eigenen Termin (neu oder bearbeiten). [linkTo]: neue Termine gleich mit dieser Idee verknüpfen.
Future<void> showEventDialog(BuildContext context, {DateTime? day, CalEvent? existing, Entry? linkTo}) {
  final store = AppScope.of(context);
  var linked = [...?existing?.entryIds, if (existing == null && linkTo != null) linkTo.id];
  final title = TextEditingController(text: existing?.title ?? '');
  final note = TextEditingController(text: existing?.note ?? '');
  var date = existing?.start ?? day ?? DateTime.now();
  var allDay = existing?.allDay ?? true;
  var time = existing == null || existing.allDay
      ? const TimeOfDay(hour: 10, minute: 0)
      : TimeOfDay.fromDateTime(existing.start);
  int? reminder = existing?.reminderMinutes;

  return showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> save() async {
          if (title.text.trim().isEmpty) return;
          final start = allDay
              ? DateTime(date.year, date.month, date.day)
              : DateTime(date.year, date.month, date.day, time.hour, time.minute);
          if (existing != null) {
            existing
              ..title = title.text.trim()
              ..start = start
              ..allDay = allDay
              ..note = note.text
              ..reminderMinutes = reminder
              ..entryIds = linked;
            await store.saveEvent(existing);
          } else {
            await store.createEvent(
              title.text.trim(),
              start,
              allDay: allDay,
              reminderMinutes: reminder,
              note: note.text,
              entryIds: linked,
            );
          }
          if (ctx.mounted) Navigator.pop(ctx);
        }

        return AlertDialog(
          title: Text(existing == null ? 'Neuer Termin' : 'Termin bearbeiten'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: title,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: 'Titel'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(DateFormat('EEEE, d. MMMM yyyy').format(date)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) setState(() => date = d);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ganztägig'),
                    value: allDay,
                    onChanged: (v) => setState(() => allDay = v),
                  ),
                  if (!allDay)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.schedule, size: 18),
                      label: Text(
                        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')} Uhr',
                      ),
                      onPressed: () async {
                        final t = await showTimePicker(context: ctx, initialTime: time);
                        if (t != null) setState(() => time = t);
                      },
                    ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: reminder,
                    decoration: const InputDecoration(labelText: 'Erinnerung'),
                    items: [
                      for (final e in reminderOptions.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => reminder = v),
                  ),
                  if (allDay && reminder != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Bei ganztägigen Terminen gilt 9:00 Uhr als Startzeit.',
                        style: TextStyle(fontSize: 12, color: Palette.of(ctx).muted),
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: note,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Notiz (optional)'),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Verknüpfte Ideen',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Palette.of(ctx).ink),
                  ),
                  const SizedBox(height: 4),
                  for (final id in linked)
                    if (store.entry(id) case final e? when !e.deleted)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.lightbulb_outline, size: 20, color: Palette.of(ctx).kind(DayItemKind.idea)),
                        title: Text(e.title.isEmpty ? 'Ohne Titel' : e.title, overflow: TextOverflow.ellipsis),
                        subtitle: Text(store.category(e.categoryId)?.name ?? '', overflow: TextOverflow.ellipsis),
                        onTap: () => openEntry(ctx, e),
                        trailing: IconButton(
                          tooltip: 'Verknüpfung entfernen',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() => linked = linked.where((x) => x != id).toList()),
                        ),
                      ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add_link, size: 18),
                      label: const Text('Idee verknüpfen'),
                      onPressed: () async {
                        final e = await showDialog<Entry>(
                          context: ctx,
                          builder: (_) => EntryPicker(exclude: linked.toSet()),
                        );
                        if (e != null) setState(() => linked = [...linked, e.id]);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () async {
                  await store.deleteEvent(existing);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Löschen'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            FilledButton(onPressed: save, child: const Text('Speichern')),
          ],
        );
      },
    ),
  );
}
