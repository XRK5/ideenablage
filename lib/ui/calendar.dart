import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'board.dart';
import 'entry_page.dart';
import 'event_dialog.dart';
import 'pan_zoom.dart' show typingInField;
import 'shell.dart' show SettingsGear;
import 'theme.dart';
import 'view_memory.dart';
import '../i18n.dart';

/// Wunsch, den Kalender an einem Tag zu öffnen (z. B. vom Widget „Heute“). Die Shell hört darauf.
final calendarRequest = ValueNotifier<DateTime?>(null);

/// Monatskalender mit Ideen, eigenen Terminen, Abos, Feiertagen und Erinnerungen.
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  DateTime month = DateTime.now();
  DateTime selected = DateTime.now();
  ViewMemory? _memory;

  /// Zeitpunkt und Tag des letzten Klicks (für den Doppelklick).
  DateTime _lastPick = DateTime(2000);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_memory != null) return;
    final memory = _memory = ViewMemory.of(AppScope.of(context));
    // Gewünschter Tag, sonst wo man zuletzt war, sonst heute.
    final wish = calendarRequest.value;
    calendarRequest.value = null;
    _go(wish ?? memory.day ?? DateTime.now(), wish == null ? memory.month : null);
  }

  /// Zeigt [day] (und seinen Monat, außer [shown] sagt etwas anderes).
  void _go(DateTime day, [DateTime? shown]) {
    selected = dayOf(day);
    month = shown ?? DateTime(day.year, day.month);
    _memory
      ?..day = selected
      ..month = month;
  }

  @override
  void initState() {
    super.initState();
    // Kalender geöffnet: abonnierte Kalender auffrischen, falls sie älter als 30 Minuten sind.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.of(context).refreshFeeds(ifOlderThan: AppStore.feedMaxAge);
    });
  }

  /// Blättert um [delta] Monate. Das Tagesfeld geht mit: im aktuellen Monat auf heute, sonst auf
  /// denselben Tag des neuen Monats.
  void _shift(int delta) {
    final m = DateTime(month.year, month.month + delta), now = DateTime.now();
    final last = DateTime(m.year, m.month + 1, 0).day;
    setState(() => _go(
        m.year == now.year && m.month == now.month ? now : DateTime(m.year, m.month, math.min(selected.day, last)), m));
  }

  void _today() => setState(() => _go(DateTime.now()));

  /// Klick wählt den Tag, Doppelklick legt dort einen Termin an.
  void _pick(DateTime d) {
    final now = DateTime.now();
    final again = sameDay(d, selected) && now.difference(_lastPick) < const Duration(milliseconds: 400);
    _lastPick = again ? DateTime(2000) : now;
    setState(() => _go(d, month));
    if (again) showEventDialog(context, day: d);
  }

  /// Pfeile links/rechts (und Bild auf/ab) blättern, Pos1 springt auf heute.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || typingInField()) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    if (k.isAltPressed || k.isControlPressed || k.isMetaPressed || k.isShiftPressed) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.pageUp:
        _shift(-1);
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.pageDown:
        _shift(1);
      case LogicalKeyboardKey.home:
        _today();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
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
        Row(
          mainAxisSize: narrow ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              DateFormat(tr('MMMM yyyy')).format(month),
              style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink),
            ),
            if (narrow) const SettingsGear(),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (store.feeds.isNotEmpty)
              IconButton(
                tooltip: tr('Abonnierte Kalender aktualisieren'),
                onPressed: store.refreshing ? null : store.refreshFeeds,
                icon: store.refreshing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync),
              ),
            IconButton.outlined(
              tooltip: tr('Vorheriger Monat'),
              onPressed: () => _shift(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            const SizedBox(width: 6),
            OutlinedButton(onPressed: _today, child: Text(tr('Heute'))),
            const SizedBox(width: 6),
            IconButton.outlined(
              tooltip: tr('Nächster Monat'),
              onPressed: () => _shift(1),
              icon: const Icon(Icons.chevron_right),
            ),
            if (!narrow) const SettingsGear(),
          ],
        ),
      ],
    );

    final legend = Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        if (store.showIdeasInCalendar) _legend(p, p.kind(DayItemKind.idea), tr('Ideen')),
        _legend(p, p.kind(DayItemKind.event), tr('Termine')),
        if (store.feeds.isNotEmpty) _legend(p, p.external, tr('Abonniert')),
        _legend(p, p.holiday, tr('Feiertage ({0})', {'0': store.holidayRegion.short})),
        _legend(p, p.reminder, tr('Erinnerungen')),
      ],
    );

    // [height]: Platz für alle Wochen zusammen; ohne Angabe feste Höhe.
    Widget grid([double? height]) => _MonthGrid(month: month, selected: selected, compact: narrow, height: height, onPick: _pick);
    final panel = _DayPanel(day: selected);
    final top = [
      header,
      const SizedBox(height: 12),
      legend,
      if (store.feedError != null) ...[
        const SizedBox(height: 8),
        Text(store.feedError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
      ],
      const SizedBox(height: 16),
    ];

    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: Scaffold(
      backgroundColor: p.ground,
      floatingActionButton: narrow
          ? FloatingActionButton(
              tooltip: tr('Neuer Termin'),
              onPressed: () => showEventDialog(context, day: selected),
              child: const Icon(Icons.add),
            )
          : null,
      body: GestureDetector(
        // Handy und Touchscreen: nach links/rechts wischen blättert.
        supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v.abs() > 250) _shift(v < 0 ? 1 : -1);
        },
        child: sideBySide
            // Breites Fenster: Die Wochen teilen sich die ganze Höhe, das Tagesfeld scrollt für sich.
            ? Padding(
                padding: const EdgeInsets.fromLTRB(32, 28, 32, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...top,
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: LayoutBuilder(builder: (_, box) => SingleChildScrollView(child: grid(box.maxHeight))),
                          ),
                          const SizedBox(width: 24),
                          SizedBox(width: 300, child: SingleChildScrollView(child: panel)),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            : ListView(
                padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 96),
                children: [...top, grid(), const SizedBox(height: 16), panel],
              ),
      ),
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
  const _MonthGrid({required this.month, required this.selected, required this.onPick, required this.compact, this.height});
  final DateTime month;
  final DateTime selected;
  final ValueChanged<DateTime> onPick;
  final bool compact;

  /// Verfügbare Höhe für den ganzen Monat, null = feste Höhe je Tag.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final first = DateTime(month.year, month.month, 1);
    final start = DateTime(first.year, first.month, 1 - (first.weekday - 1));
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((first.weekday - 1 + daysInMonth) / 7).ceil();
    final now = DateTime.now();
    // Kopfzeile mit den Wochentagen: etwa 24 Pixel, zwischen den Wochen je 4.
    final cell = compact ? 58.0 : math.max(92.0, height == null ? 112.0 : ((height! - 24) / weeks - 4).floorToDouble());
    final wd = [tr('Mo'), tr('Di'), tr('Mi'), tr('Do'), tr('Fr'), tr('Sa'), tr('So')];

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
                    maxLines: 1,
                    style: TextStyle(fontSize: 12, height: 1.3, fontWeight: FontWeight.w600, color: p.muted),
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
                            height: cell,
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
    required this.height,
    required this.onTap,
  });
  final double height;
  final DateTime date;
  final List<DayItem> items;
  final bool inMonth, isToday, isSelected, isHoliday, compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    // So viele Einträge passen in das Feld (eine Zeile bleibt für „+3 weitere“).
    final line = MediaQuery.textScalerOf(context).scale(11) * 1.3 + 4;
    final fit = math.max(1, (height - 12 - 27) ~/ line);
    final shown = items.length <= fit ? items.length : fit - 1;
    final bg = !inMonth ? p.out : (isHoliday ? p.holidayBg : p.card);
    return Semantics(
      button: true,
      label: tr('{0}, {1} Einträge', {'0': DateFormat(tr('d. MMMM')).format(date), '1': items.length}),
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
            height: height,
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
                    for (final it in items.take(shown)) _chip(p, it),
                    if (items.length > shown)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(tr('+{0} weitere', {'0': items.length - shown}),
                            maxLines: 1, style: TextStyle(fontSize: 11, height: 1.3, color: p.muted)),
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
        it.time == null ? it.label : '${DateFormat('HH:mm').format(it.time!)} ${it.label}',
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
      tooltip: done ? tr('Haken entfernen') : tr('Als erledigt abhaken'),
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
      DayItemKind.idea: tr('Idee angelegt'),
      DayItemKind.event: tr('Termin'),
      DayItemKind.external: tr('Abonniert'),
      DayItemKind.holiday: tr('Feiertag'),
      DayItemKind.reminder: tr('Erinnerung'),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              DateFormat(tr('EEEE, d. MMMM')).format(day),
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: p.ink),
            ),
            const SizedBox(height: 12),
            if (items.isEmpty) Text(tr('Nichts an diesem Tag.'), style: TextStyle(fontSize: 14, color: p.muted)),
            for (final it in items)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  if (it.entry != null) {
                    openEntry(context, it.entry!);
                  } else if (it.event != null) {
                    showEventDialog(context, existing: it.event, occurrence: it.occurrence);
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
                                      ).map((e) => e.title.isEmpty ? tr('Ohne Titel') : e.title).join(', '),
                                      child: Icon(Icons.lightbulb_outline, size: 16, color: p.kind(DayItemKind.idea)),
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              [
                                if (it.time != null)
                                  it.endTime != null
                                      ? tr('{0} – {1} Uhr', {'0': DateFormat('HH:mm').format(it.time!), '1': DateFormat('HH:mm').format(it.endTime!)})
                                      : tr('{0} Uhr', {'0': DateFormat('HH:mm').format(it.time!)}),
                                if (it.dayNo > 0) tr('Tag {0} von {1}', {'0': it.dayNo, '1': it.dayCount}),
                                if (it.event?.repeat != null) tr('Serie'),
                                if (it.location.isNotEmpty) it.location,
                                it.kind == DayItemKind.external
                                    ? it.external!.feed.name
                                    : (it.kind == DayItemKind.holiday && !it.official
                                          ? tr('Gedenktag')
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
              label: Text(tr('Termin oder Erinnerung')),
            ),
          ],
        ),
      ),
    );
  }
}

final reminderOptions = <int?, String>{
  null: tr('Keine Erinnerung'),
  0: tr('Zur Startzeit'),
  5: tr('5 Minuten vorher'),
  15: tr('15 Minuten vorher'),
  30: tr('30 Minuten vorher'),
  60: tr('1 Stunde vorher'),
  120: tr('2 Stunden vorher'),
  1440: tr('1 Tag vorher'),
  2880: tr('2 Tage vorher'),
  10080: tr('1 Woche vorher'),
};

/// Datum eines Termins als Text, z. B. „Fr., 12. Dez. 2026, 10:00 – 11:30 Uhr“ (mit Ende und Serie).
String eventDateLabel(CalEvent ev) =>
    rangeLabel(ev.start, ev.end, ev.allDay, ev.dayCount) +
    (ev.repeat == null ? '' : ' · ${describeRepeat(ev.repeat!, ev.start)}');

/// Beginn und Ende als Text. [end] ist bei ganztägigen Terminen der letzte Tag (einschließlich).
String rangeLabel(DateTime start, DateTime? end, bool allDay, int dayCount) {
  final from = dateLabel(start, allDay);
  if (end == null || (allDay && dayCount == 1)) return from;
  if (allDay) return from + tr(' bis {0}', {'0': DateFormat(tr('EE, d. MMM yyyy')).format(end)});
  if (dayCount > 1) return from + tr(' bis {0} Uhr', {'0': DateFormat(tr('EE, d. MMM, HH:mm')).format(end)});
  return tr('{0} – {1} Uhr', {'0': DateFormat(tr('EE, d. MMM yyyy, HH:mm')).format(start), '1': DateFormat('HH:mm').format(end)});
}

String dateLabel(DateTime start, bool allDay) => allDay
    ? DateFormat(tr('EE, d. MMM yyyy')).format(start)
    : tr('{0} Uhr', {'0': DateFormat(tr('EE, d. MMM yyyy, HH:mm')).format(start)});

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
                  '${rangeLabel(x.start, x.end == null || !x.end!.isAfter(x.start) ? null : (x.allDay ? addDays(x.end!, -1) : x.end), x.allDay, x.dayCount)} · ${x.feed.name}',
                  style: TextStyle(fontSize: 14, color: p.muted),
                ),
                if (x.location.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.place_outlined, size: 18, color: p.muted),
                      const SizedBox(width: 8),
                      Expanded(child: SelectableText(x.location.trim(), style: TextStyle(fontSize: 14, color: p.ink))),
                    ],
                  ),
                ],
                if (x.description.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.notes, size: 18, color: p.muted),
                      const SizedBox(width: 8),
                      Expanded(child: SelectableText(x.description, style: TextStyle(fontSize: 14, height: 1.4, color: p.ink))),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  tr('Verknüpfte Ideen'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
                ),
                const SizedBox(height: 4),
                if (linked.isEmpty) Text(tr('Noch keine.'), style: TextStyle(fontSize: 13, color: p.muted)),
                for (final e in linked)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.lightbulb_outline, size: 20, color: p.kind(DayItemKind.idea)),
                    title: Text(e.title.isEmpty ? tr('Ohne Titel') : e.title, overflow: TextOverflow.ellipsis),
                    subtitle: Text(store.category(e.categoryId)?.name ?? '', overflow: TextOverflow.ellipsis),
                    onTap: () => openEntry(ctx, e),
                    trailing: IconButton(
                      tooltip: tr('Verknüpfung entfernen'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => store.unlinkExternal(x.key, e),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_link, size: 18),
                    label: Text(tr('Idee verknüpfen')),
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
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Schließen')))],
      );
    },
  );
}

// Der Dialog für eigene Termine steht in event_dialog.dart.
