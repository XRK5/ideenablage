import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'board.dart';
import 'calendar.dart';
import 'entry_page.dart';
import 'theme.dart';
import '../i18n.dart';

enum _Scope { one, all }

enum _EndKind { never, date, count }

/// Fragt bei Serien, ob nur dieser Termin oder die ganze Serie gemeint ist.
Future<_Scope?> _askScope(BuildContext context, {required bool delete}) => showDialog<_Scope>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(delete ? tr('Serientermin löschen') : tr('Serientermin ändern')),
        content: Text(delete
            ? tr('Nur diesen Termin löschen oder die ganze Serie?')
            : tr('Nur diesen Termin ändern oder die ganze Serie?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
          OutlinedButton(onPressed: () => Navigator.pop(c, _Scope.one), child: Text(tr('Nur diesen'))),
          FilledButton(onPressed: () => Navigator.pop(c, _Scope.all), child: Text(delete ? tr('Ganze Serie') : tr('Alle Termine'))),
        ],
      ),
    );

String _hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
DateTime _d(DateTime x) => DateTime(x.year, x.month, x.day);

/// Dialog für einen eigenen Termin (neu oder bearbeiten), mit Ende, Ort und Wiederholung.
/// [occurrence]: angeklickter Tag eines Serientermins. [linkTo]: neue Termine gleich mit dieser Idee verknüpfen.
Future<void> showEventDialog(BuildContext context,
    {DateTime? day, CalEvent? existing, Entry? linkTo, DateTime? occurrence}) {
  final store = AppScope.of(context);
  var linked = [...?existing?.entryIds, if (existing == null && linkTo != null) linkTo.id];
  final title = TextEditingController(text: existing?.title ?? '');
  final note = TextEditingController(text: existing?.note ?? '');
  final location = TextEditingController(text: existing?.location ?? '');
  final series = existing?.repeat != null;
  final occ = series ? (occurrence ?? existing!.start) : existing?.start;
  // Angezeigt wird das angeklickte Vorkommen (bei Serien), sonst der Termin selbst.
  final shownStart = existing == null
      ? null
      : DateTime(occ!.year, occ.month, occ.day, existing.start.hour, existing.start.minute);
  var startDate = shownStart ?? day ?? DateTime.now();
  var allDay = existing?.allDay ?? true;
  var startTime = existing == null || existing.allDay
      ? const TimeOfDay(hour: 10, minute: 0)
      : TimeOfDay.fromDateTime(existing.start);
  // Ende: Standard eine Stunde nach Beginn bzw. gleicher Tag.
  final dur = existing?.duration ?? Duration.zero;
  var hasEnd = existing?.end != null;
  var endDate = shownStart == null ? startDate : (existing!.allDay ? addDays(shownStart, existing.dayCount - 1) : shownStart.add(dur));
  var endTime = existing?.end != null && !existing!.allDay
      ? TimeOfDay.fromDateTime(existing.end!)
      : TimeOfDay(hour: (startTime.hour + 1) % 24, minute: startTime.minute);
  int? reminder = existing?.reminderMinutes;
  var alarm = existing?.alarm ?? false;
  final r0 = existing?.repeat;
  RepeatFreq? freq = r0?.freq;
  final interval = TextEditingController(text: '${r0?.interval ?? 1}');
  var weekdays = {...?r0?.weekdays};
  var monthMode = r0?.monthMode ?? MonthMode.dayOfMonth;
  var endKind = r0?.until != null ? _EndKind.date : (r0?.count != null ? _EndKind.count : _EndKind.never);
  var until = r0?.until ?? DateTime(startDate.year, startDate.month + 3, startDate.day);
  final count = TextEditingController(text: '${r0?.count ?? 10}');
  var titleMissing = false;
  final titleFocus = FocusNode();
  // Stand beim Öffnen: nur wenn sich etwas geändert hat, fragt das Schließen nach.
  String? opened;

  return showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        DateTime start() => allDay
            ? _d(startDate)
            : DateTime(startDate.year, startDate.month, startDate.day, startTime.hour, startTime.minute);
        DateTime? end() {
          if (!hasEnd) return null;
          if (allDay) return _d(endDate).isAfter(_d(startDate)) ? _d(endDate) : null;
          final e = DateTime(endDate.year, endDate.month, endDate.day, endTime.hour, endTime.minute);
          return e.isAfter(start()) ? e : null;
        }

        Repeat? repeat() {
          if (freq == null) return null;
          return Repeat(
            freq: freq!,
            interval: (int.tryParse(interval.text.trim()) ?? 1).clamp(1, 999),
            weekdays: freq == RepeatFreq.weekly ? (weekdays.toList()..sort()) : [],
            monthMode: monthMode,
            until: endKind == _EndKind.date ? _d(until) : null,
            count: endKind == _EndKind.count ? (int.tryParse(count.text.trim()) ?? 10).clamp(1, 9999) : null,
          );
        }

        void apply(CalEvent ev, {required bool withRepeat}) {
          ev
            ..title = title.text.trim()
            ..start = start()
            ..end = end()
            ..allDay = allDay
            ..location = location.text.trim()
            ..note = note.text
            ..reminderMinutes = reminder
            ..alarm = reminder != null && alarm
            ..entryIds = linked;
          if (withRepeat) ev.repeat = repeat();
        }

        String state() => [
              title.text, location.text, note.text, start(), end(), allDay, hasEnd, reminder, alarm, //
              linked.join(','), jsonOf(repeat()),
            ].join('|');
        opened ??= state();

        Future<void> save() async {
          if (title.text.trim().isEmpty) {
            setState(() => titleMissing = true);
            titleFocus.requestFocus();
            return;
          }
          if (existing == null) {
            final ev = CalEvent(id: store.newId(), title: '', start: start());
            apply(ev, withRepeat: true);
            await store.saveEvent(ev);
          } else if (series) {
            final scope = await _askScope(ctx, delete: false);
            if (scope == null) return;
            if (scope == _Scope.one) {
              await store.detachOccurrence(existing, occ!, (single) => apply(single, withRepeat: false));
            } else {
              // Ganze Serie: Verschiebt man das angeklickte Vorkommen, verschiebt sich die Serie mit.
              final shift = daysBetween(occ!, startDate);
              final newStart = start();
              final seriesStart = DateTime(existing.start.year, existing.start.month, existing.start.day + shift,
                  newStart.hour, newStart.minute);
              final e = end();
              final length = e?.difference(newStart);
              final days = e == null ? 0 : daysBetween(newStart, e);
              final oldRepeat = existing.repeat;
              apply(existing, withRepeat: true);
              existing.start = seriesStart;
              existing.end = length == null ? null : (allDay ? addDays(seriesStart, days) : seriesStart.add(length));
              // Ausgelassene Tage wandern mit, sonst tauchen gelöschte Termine wieder auf.
              if (shift != 0) {
                existing.exDates = [for (final k in existing.exDates) dayKey(addDays(parseDayKey(k) ?? existing.start, shift))];
              }
              // Geänderte Regel: ausgelassene/abgehakte Tage passen nicht mehr sicher dazu.
              if (shift != 0 || jsonOf(oldRepeat) != jsonOf(existing.repeat)) {
                existing.doneDates = [];
                existing.doneTimes = {};
              }
              await store.saveEvent(existing);
            }
          } else {
            apply(existing, withRepeat: true);
            await store.saveEvent(existing);
          }
          if (ctx.mounted) Navigator.pop(ctx);
        }

        Future<void> delete() async {
          if (series) {
            final scope = await _askScope(ctx, delete: true);
            if (scope == null) return;
            if (scope == _Scope.one) {
              await store.skipOccurrence(existing!, occ!);
            } else {
              await store.deleteEvent(existing!);
            }
          } else {
            await store.deleteEvent(existing!);
          }
          if (ctx.mounted) Navigator.pop(ctx);
        }

        Future<DateTime?> pickDate(DateTime initial) => showDatePicker(
              context: ctx,
              initialDate: initial,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );

        Widget dateButton(DateTime d, ValueChanged<DateTime> onPick) => OutlinedButton.icon(
              icon: const Icon(Icons.event, size: 18),
              label: Text(DateFormat(tr('EE, d. MMM yyyy')).format(d)),
              onPressed: () async {
                final x = await pickDate(d);
                if (x != null) setState(() => onPick(x));
              },
            );

        Widget timeButton(TimeOfDay t, ValueChanged<TimeOfDay> onPick) => OutlinedButton.icon(
              icon: const Icon(Icons.schedule, size: 18),
              label: Text(tr('{0} Uhr', {'0': _hm(t)})),
              onPressed: () async {
                final x = await showTimePicker(context: ctx, initialTime: t);
                if (x != null) setState(() => onPick(x));
              },
            );

        Widget label(String s) => Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Text(s, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
            );

        final r = repeat();
        return PopScope(
          // Klick daneben, Esc oder Zurück: bei Änderungen erst fragen, statt sie still zu verwerfen.
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            if (state() == opened) {
              Navigator.pop(ctx);
              return;
            }
            final v = await showDialog<bool>(
              context: ctx,
              builder: (c) => AlertDialog(
                title: Text(tr('Änderungen speichern?')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Zurück'))),
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Verwerfen'))),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Speichern'))),
                ],
              ),
            );
            if (v == null || !ctx.mounted) return;
            v ? await save() : Navigator.pop(ctx);
          },
          child: AlertDialog(
          title: Text(existing == null ? tr('Neuer Termin') : tr('Termin bearbeiten')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (series)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        tr('Teil einer Serie: {0}', {'0': describeRepeat(existing!.repeat!, existing.start)}),
                        style: TextStyle(fontSize: 13, color: p.muted),
                      ),
                    ),
                  TextField(
                    controller: title,
                    focusNode: titleFocus,
                    autofocus: existing == null,
                    decoration: InputDecoration(labelText: tr('Titel'), errorText: titleMissing ? tr('Bitte einen Titel eingeben.') : null),
                    onChanged: titleMissing ? (_) => setState(() => titleMissing = false) : null,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: location,
                    decoration: InputDecoration(labelText: tr('Ort (optional)'), prefixIcon: Icon(Icons.place_outlined)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Ganztägig')),
                    value: allDay,
                    onChanged: (v) => setState(() => allDay = v),
                  ),
                  label(tr('Beginn')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      dateButton(startDate, (x) {
                        // Ende wandert mit, damit die Dauer gleich bleibt.
                        final keep = daysBetween(startDate, endDate);
                        // Wöchentlich: die Wochentage wandern mit (Dienstag auf Mittwoch schieben).
                        final by = x.weekday - startDate.weekday;
                        if (series || weekdays.length == 1) weekdays = {for (final d in weekdays) (d - 1 + by) % 7 + 1};
                        startDate = x;
                        endDate = addDays(_d(x), keep < 0 ? 0 : keep);
                      }),
                      if (!allDay) timeButton(startTime, (x) => startTime = x),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(allDay ? tr('Mehrere Tage') : tr('Mit Ende')),
                    value: hasEnd,
                    onChanged: (v) => setState(() {
                      hasEnd = v;
                      if (v && allDay && !_d(endDate).isAfter(_d(startDate))) endDate = addDays(_d(startDate), 1);
                      if (v && !allDay && _d(endDate).isBefore(_d(startDate))) endDate = startDate;
                    }),
                  ),
                  if (hasEnd) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(allDay ? tr('Bis einschließlich') : tr('Ende'), style: TextStyle(fontSize: 13, color: p.muted)),
                        dateButton(endDate, (x) => endDate = x),
                        if (!allDay) timeButton(endTime, (x) => endTime = x),
                      ],
                    ),
                    if (end() == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(tr('Das Ende liegt nicht nach dem Beginn und wird ignoriert.'),
                            style: TextStyle(fontSize: 12, color: p.reminder)),
                      ),
                  ],
                  label(tr('Wiederholen')),
                  DropdownButtonFormField<RepeatFreq?>(
                    initialValue: freq,
                    decoration: const InputDecoration(isDense: true),
                    items: [
                      DropdownMenuItem(value: null, child: Text(tr('Nie'))),
                      DropdownMenuItem(value: RepeatFreq.daily, child: Text(tr('Täglich'))),
                      DropdownMenuItem(value: RepeatFreq.weekly, child: Text(tr('Wöchentlich'))),
                      DropdownMenuItem(value: RepeatFreq.monthly, child: Text(tr('Monatlich'))),
                      DropdownMenuItem(value: RepeatFreq.yearly, child: Text(tr('Jährlich'))),
                    ],
                    onChanged: (v) => setState(() {
                      freq = v;
                      if (v == RepeatFreq.weekly && weekdays.isEmpty) weekdays = {startDate.weekday};
                    }),
                  ),
                  if (freq != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(trc('Intervall', 'Alle'), style: TextStyle(fontSize: 14, color: p.ink)),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 64,
                          child: TextField(
                            controller: interval,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: const InputDecoration(isDense: true),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          switch (freq!) {
                            RepeatFreq.daily => tr('Tag(e)'),
                            RepeatFreq.weekly => tr('Woche(n)'),
                            RepeatFreq.monthly => tr('Monat(e)'),
                            RepeatFreq.yearly => tr('Jahr(e)'),
                          },
                          style: TextStyle(fontSize: 14, color: p.ink),
                        ),
                      ],
                    ),
                    if (freq == RepeatFreq.weekly) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (var d = 1; d <= 7; d++)
                            FilterChip(
                              label: Text(weekdayShort[d - 1]),
                              selected: weekdays.contains(d),
                              showCheckmark: false,
                              onSelected: (on) => setState(() {
                                if (on) {
                                  weekdays.add(d);
                                } else if (weekdays.length > 1) {
                                  weekdays.remove(d);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                    if (freq == RepeatFreq.monthly) ...[
                      const SizedBox(height: 10),
                      SegmentedButton<MonthMode>(
                        segments: [
                          ButtonSegment(value: MonthMode.dayOfMonth, label: Text(monthModeLabel(MonthMode.dayOfMonth, startDate))),
                          ButtonSegment(
                              value: MonthMode.weekdayOfMonth, label: Text(monthModeLabel(MonthMode.weekdayOfMonth, startDate))),
                        ],
                        selected: {monthMode},
                        onSelectionChanged: (x) => setState(() => monthMode = x.first),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(tr('Endet'), style: TextStyle(fontSize: 14, color: p.ink)),
                        DropdownButton<_EndKind>(
                          value: endKind,
                          items: [
                            DropdownMenuItem(value: _EndKind.never, child: Text(tr('nie'))),
                            DropdownMenuItem(value: _EndKind.date, child: Text(tr('am'))),
                            DropdownMenuItem(value: _EndKind.count, child: Text(tr('nach'))),
                          ],
                          onChanged: (v) => setState(() => endKind = v ?? _EndKind.never),
                        ),
                        if (endKind == _EndKind.date) dateButton(until, (x) => until = x),
                        if (endKind == _EndKind.count) ...[
                          SizedBox(
                            width: 64,
                            child: TextField(
                              controller: count,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: const InputDecoration(isDense: true),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          Text(tr('Terminen'), style: TextStyle(fontSize: 14, color: p.ink)),
                        ],
                      ],
                    ),
                    if (r != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(describeRepeat(r, startDate), style: TextStyle(fontSize: 12, color: p.muted)),
                      ),
                  ],
                  const SizedBox(height: 14),
                  DropdownButtonFormField<int?>(
                    initialValue: reminderOptions.containsKey(reminder) ? reminder : null,
                    decoration: InputDecoration(labelText: tr('Erinnerung')),
                    items: [
                      for (final e in reminderOptions.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => reminder = v),
                  ),
                  if (allDay && reminder != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        tr('Bei ganztägigen Terminen gilt 9:00 Uhr als Startzeit.'),
                        style: TextStyle(fontSize: 12, color: p.muted),
                      ),
                    ),
                  if (reminder != null)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Als Wecker')),
                      subtitle: Text(tr('Handy: klingelt wie ein Wecker, bis du reagierst.'),
                          style: TextStyle(fontSize: 12, color: p.muted)),
                      value: alarm,
                      onChanged: (v) async {
                        setState(() => alarm = v);
                        if (v) await AppScope.remindersOf(ctx).prepareAlarms();
                      },
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: note,
                    maxLines: 3,
                    decoration: InputDecoration(labelText: tr('Notiz (optional)')),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    tr('Verknüpfte Ideen'),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
                  ),
                  const SizedBox(height: 4),
                  for (final id in linked)
                    if (store.entry(id) case final e? when !e.deleted)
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
                          onPressed: () => setState(() => linked = linked.where((x) => x != id).toList()),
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
            if (existing != null) TextButton(onPressed: delete, child: Text(tr('Löschen'))),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: save, child: Text(tr('Speichern'))),
          ],
          ),
        );
      },
    ),
  );
}

String jsonOf(Repeat? r) => r == null ? '' : r.toJson().toString();
