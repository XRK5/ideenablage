import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../main.dart';
import '../notifications.dart';
import '../store.dart';
import 'theme.dart';
import '../i18n.dart';

/// Kleiner Kalender für den Linux-Desktop: Monatsübersicht und die nächsten Termine.
/// Läuft als eigenes Fenster (`ideenablage --widget`). Ändert selbst nichts; ist die große App zu, gleicht er aber mit Dropbox ab.
class MiniCalendarApp extends StatelessWidget {
  const MiniCalendarApp({super.key, required this.store, required this.reminders});
  final AppStore store;
  final Reminders reminders;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: store,
      reminders: reminders,
      child: ValueListenableBuilder(
        valueListenable: store.themeModeNotifier,
        builder: (context, _, _) => MaterialApp(
          title: tr('Ideenablage Mini-Kalender'),
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Palette.light),
          darkTheme: buildTheme(Palette.darkPalette),
          themeMode: switch (store.themeMode) {
            ThemeModeSetting.system => ThemeMode.system,
            ThemeModeSetting.light => ThemeMode.light,
            ThemeModeSetting.dark => ThemeMode.dark,
          },
          locale: appLocale,
          supportedLocales: supportedAppLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const MiniCalendar(),
        ),
      ),
    );
  }
}

class MiniCalendar extends StatefulWidget {
  const MiniCalendar({super.key});

  @override
  State<MiniCalendar> createState() => _MiniCalendarState();
}

class _MiniCalendarState extends State<MiniCalendar> {
  late DateTime month;
  late DateTime selected;
  late DateTime today;
  Timer? _reloadTimer;
  Timer? _feedTimer;
  Timer? _syncTimer;
  bool pinned = false;
  bool autostart = false;

  @override
  void initState() {
    super.initState();
    _setToday(jump: true);
    _loadWindowState();
    // Regel aus älteren Linux-Versionen auffrischen (dort hielt KWin die Größe fest).
    Desktop.refreshPinRule();
    // Die große App ändert die Daten nebenher. Alle 30 s wird nur geprüft, ob sie etwas geändert hat
    // (eine Datei, die sie dann anfasst); nur dann wird neu eingelesen. Dabei fällt auch der Tageswechsel auf.
    _reloadTimer = Timer.periodic(const Duration(seconds: 30), (_) => _check());
    // Zusätzlich sofort reagieren, sobald die große App die Datei anfasst (nicht erst nach bis zu 30 s).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _watchStamp();
      // Ist die große App zu (z. B. nach dem Anmelden startet nur der Mini-Kalender), holt er
      // neue Stände anderer Geräte selbst aus Dropbox: gleich nach dem Start und dann alle 15 Minuten.
      _syncAlone();
    });
    _syncTimer = Timer.periodic(const Duration(minutes: 15), (_) => _syncAlone());
    // Abonnierte Kalender (z. B. Google) selbst auffrischen, aber nur wenn die große App das nicht
    // in der letzten halben Stunde getan hat.
    _feedTimer = Timer.periodic(const Duration(minutes: 10),
        (_) => AppScope.of(context).refreshFeeds(ifOlderThan: AppStore.feedMaxAge));
  }

  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _watchDebounce;

  void _watchStamp() {
    final stamp = AppScope.of(context).changeStamp;
    final name = stamp.uri.pathSegments.last;
    try {
      _watch = stamp.parent.watch().listen((ev) {
        if (!ev.path.endsWith(name)) return;
        _watchDebounce?.cancel();
        _watchDebounce = Timer(const Duration(milliseconds: 300), _check);
      }, onError: (_) {});
    } catch (_) {
      // Beobachten geht nicht: dann bleibt es bei der Prüfung alle 30 s.
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    _watchDebounce?.cancel();
    _reloadTimer?.cancel();
    _feedTimer?.cancel();
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _syncAlone() async {
    if (!mounted) return;
    await AppScope.of(context).syncFromWidget();
  }

  void _setToday({bool jump = false}) {
    final now = DateTime.now();
    final t = DateTime(now.year, now.month, now.day);
    final dayChanged = jump || t != today;
    if (!dayChanged) return;
    // Wer nicht gerade woanders hinschaut, springt beim Tageswechsel mit.
    final follow = jump || (selected == today && month == DateTime(today.year, today.month));
    today = t;
    if (follow) {
      month = DateTime(t.year, t.month);
      selected = t;
    }
  }

  DateTime? _stamp;

  bool _checking = false;
  bool _again = false;

  Future<void> _check() async {
    if (!mounted) return;
    if (_checking) {
      _again = true;
      return;
    }
    _checking = true;
    try {
      do {
        _again = false;
        await _checkNow();
      } while (_again && mounted);
    } finally {
      _checking = false;
    }
  }

  Future<void> _checkNow() async {
    final store = AppScope.of(context);
    DateTime? stamp;
    try {
      stamp = await store.changeStamp.lastModified();
    } catch (_) {}
    final changed = stamp != _stamp;
    if (changed) {
      _stamp = stamp;
      await store.reloadAll();
    }
    if (!mounted) return;
    final before = today;
    _setToday();
    // Sonst nichts neu zeichnen (die Daten melden sich selbst, wenn sie neu eingelesen wurden).
    if (changed || today != before) setState(() {});
  }

  /// Monat wechseln: ausgewählt wird der 1., im aktuellen Monat heute.
  void _shift(int delta) => setState(() {
    month = DateTime(month.year, month.month + delta);
    selected = month == DateTime(today.year, today.month) ? today : month;
  });

  Future<void> _loadWindowState() async {
    final p = await Desktop.isPinned();
    final a = await Desktop.getAutostart();
    if (mounted) {
      setState(() {
        pinned = p;
        autostart = a;
      });
    }
  }

  Future<void> _togglePinned() async {
    // Linux: startet dafür neu. Windows: gilt sofort.
    await Desktop.setPinned(!pinned);
    await _loadWindowState();
  }

  Future<void> _toggleAutostart() async {
    await Desktop.setAutostart(!autostart);
    await _loadWindowState();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    // Alles aus Sicht des angeklickten Tages: „Demnächst“ beginnt dort, „Morgen“ ist der Tag danach.
    final isToday = selected == today;
    final upcoming = upcomingItems(store, isToday ? today : selected.add(const Duration(days: 1)), days: 14);
    final selectedItems = store.itemsOn(selected);

    final header = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => Desktop.startMove(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                DateFormat(tr('MMMM yyyy')).format(month),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.ink),
              ),
            ),
            _iconButton(Icons.chevron_left, tr('Vorheriger Monat'), () => _shift(-1)),
            _iconButton(Icons.today_outlined, tr('Heute'), () => setState(() => _setToday(jump: true))),
            _iconButton(Icons.chevron_right, tr('Nächster Monat'), () => _shift(1)),
            _menu(p),
          ],
        ),
      ),
    );

    // Die Listen unter dem Monat blenden kurz über, wenn sich etwas ändert (kein Leerbild mehr).
    final lists = Column(
      key: ValueKey(_signature(selected, selectedItems, upcoming)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isToday) ...[
          _heading(p, DateFormat(tr('EEEE, d. MMMM')).format(selected)),
          if (selectedItems.isEmpty) _empty(p, tr('Nichts an diesem Tag.')),
          for (final it in selectedItems) _ItemRow(item: it),
          const SizedBox(height: 10),
        ],
        _heading(p, tr('Demnächst')),
        if (upcoming.isEmpty) _empty(p, tr('Keine Termine in den zwei Wochen danach.')),
        for (final u in upcoming) _ItemRow(item: u.item, day: u.day, from: selected),
      ],
    );

    return Scaffold(
      backgroundColor: p.ground,
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                  children: [
                    _MiniMonthGrid(
                      month: month,
                      selected: selected,
                      today: today,
                      onPick: (d) => setState(() {
                        selected = d;
                        // Tag aus dem Vor- oder Folgemonat: dorthin wechseln.
                        if (d.month != month.month || d.year != month.year) month = DateTime(d.year, d.month);
                      }),
                    ),
                    const SizedBox(height: 10),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                      child: lists,
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Festgemacht hat das Fenster keinen Rahmen: Griff unten rechts zum Ändern der Größe.
          if (pinned)
            Positioned(
              right: 0,
              bottom: 0,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeDownRight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => Desktop.startResize(),
                  child: Tooltip(
                    message: tr('Ziehen, um die Größe zu ändern'),
                    waitDuration: const Duration(milliseconds: 600),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CustomPaint(painter: _GripPainter(p.muted.withValues(alpha: .7))),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Kurzer Fingerabdruck des Inhalts: Nur wenn er sich ändert, wird übergeblendet.
  static String _signature(DateTime selected, List<DayItem> sel, List<UpcomingItem> up) => [
    selected.toIso8601String(),
    for (final it in sel) '${it.kind.name}|${it.label}|${it.time}|${it.done}',
    '#',
    for (final u in up) '${u.day}|${u.item.kind.name}|${u.item.label}|${u.item.time}|${u.item.done}',
  ].join('\n');

  Widget _iconButton(IconData icon, String tip, VoidCallback onTap) =>
      IconButton(tooltip: tip, visualDensity: VisualDensity.compact, iconSize: 20, onPressed: onTap, icon: Icon(icon));

  Widget _menu(Palette p) => PopupMenuButton<String>(
    tooltip: tr('Menü'),
    icon: const Icon(Icons.more_vert, size: 20),
    onSelected: (v) {
      switch (v) {
        case 'open':
          Desktop.openMainApp();
        case 'pin':
          _togglePinned();
        case 'autostart':
          _toggleAutostart();
        case 'close':
          exit(0);
      }
    },
    itemBuilder: (context) => [
      PopupMenuItem(value: 'open', child: Text(tr('Große App öffnen'))),
      const PopupMenuDivider(),
      if (Desktop.canPin)
        PopupMenuItem(
          value: 'pin',
          child: Text(pinned ? tr('Vom Desktop lösen (mit Rahmen)') : tr('Auf dem Desktop festmachen')),
        ),
      PopupMenuItem(
        value: 'autostart',
        child: Row(
          children: [
            Expanded(child: Text(tr('Beim Anmelden starten'))),
            Icon(autostart ? Icons.check_box : Icons.check_box_outline_blank, size: 20, color: p.accent),
          ],
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(value: 'close', child: Text(tr('Mini-Kalender schließen'))),
    ],
  );

  Widget _heading(Palette p, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.muted),
    ),
  );

  Widget _empty(Palette p, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
    child: Text(text, style: TextStyle(fontSize: 13, color: p.muted)),
  );
}

/// Ein Eintrag für „Demnächst“: Tag + Termin.
class UpcomingItem {
  UpcomingItem(this.day, this.item);
  final DateTime day;
  final DayItem item;
}

/// „Heute“, „Morgen“ oder Datum, gesehen vom Tag [from] aus.
String dayLabelFrom(DateTime from, DateTime day) {
  final diff = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
  final now = DateTime.now();
  final isRealToday = from.year == now.year && from.month == now.month && from.day == now.day;
  return switch (diff) {
    0 when isRealToday => tr('Heute'),
    1 when isRealToday => tr('Morgen'),
    0 => DateFormat(tr('EE d. MMM')).format(day),
    1 => tr('Morgen · {0}', {'0': DateFormat(tr('EE d. MMM')).format(day)}),
    _ => DateFormat(tr('EE d. MMM')).format(day),
  };
}

/// Termine, Abo-Termine, Erinnerungen und Feiertage ab [from] (ohne angelegte Ideen).
/// Ist [from] heute, fällt schon Vorbeigegangenes weg.
List<UpcomingItem> upcomingItems(AppStore store, DateTime from, {int days = 14, int max = 12}) {
  final out = <UpcomingItem>[];
  final now = DateTime.now();
  final fromToday = from.year == now.year && from.month == now.month && from.day == now.day;
  for (var i = 0; i < days && out.length < max; i++) {
    final d = DateTime(from.year, from.month, from.day + i);
    final items = store.itemsOn(d).where((it) => it.kind != DayItemKind.idea).toList()
      ..sort((a, b) {
        // Ganztägiges zuerst, dann nach Uhrzeit.
        if (a.time == null && b.time == null) return 0;
        if (a.time == null) return -1;
        if (b.time == null) return 1;
        return a.time!.compareTo(b.time!);
      });
    for (final it in items) {
      // Heute schon Vorbeigegangenes (mit Uhrzeit) weglassen.
      final past = it.time != null && it.time!.isBefore(now.subtract(const Duration(minutes: 30)));
      if (fromToday && i == 0 && past) continue;
      out.add(UpcomingItem(d, it));
      if (out.length >= max) break;
    }
  }
  return out;
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, this.day, this.from});
  final DayItem item;
  final DateTime? day;

  /// Angeklickter Tag: „Heute“/„Morgen“ beziehen sich auf ihn.
  final DateTime? from;

  String _when() {
    final parts = <String>[];
    if (day != null && from != null) {
      parts.add(dayLabelFrom(from!, day!));
    }
    if (item.time != null) parts.add(tr('{0} Uhr', {'0': DateFormat('HH:mm').format(item.time!)}));
    if (item.kind == DayItemKind.holiday) parts.add(item.official ? tr('Feiertag') : tr('Gedenktag'));
    if (item.kind == DayItemKind.reminder) parts.add(tr('Erinnerung'));
    if (item.kind == DayItemKind.external) parts.add(item.external!.feed.name);
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final base = item.kind == DayItemKind.external ? p.category(item.external!.feed.color) : p.kind(item.kind);
    final color = item.done ? p.muted.withValues(alpha: .5) : base;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: Desktop.openMainApp,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 32,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: item.done ? p.muted : p.ink,
                      decoration: item.done ? TextDecoration.lineThrough : null,
                      decorationColor: p.muted,
                    ),
                  ),
                  Text(
                    _when(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: p.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMonthGrid extends StatelessWidget {
  const _MiniMonthGrid({required this.month, required this.selected, required this.today, required this.onPick});
  final DateTime month, selected, today;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final first = DateTime(month.year, month.month, 1);
    final start = DateTime(first.year, first.month, 1 - (first.weekday - 1));
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((first.weekday - 1 + daysInMonth) / 7).ceil();
    final wd = [tr('Mo'), tr('Di'), tr('Mi'), tr('Do'), tr('Fr'), tr('Sa'), tr('So')];

    return Column(
      children: [
        Row(
          children: [
            for (final w in wd)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      w,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.muted),
                    ),
                  ),
                ),
              ),
          ],
        ),
        for (var w = 0; w < weeks; w++)
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final d = DateTime(start.year, start.month, start.day + w * 7 + i);
                      final inMonth = d.month == month.month;
                      final items = store.itemsOn(d);
                      final isHoliday = items.any((x) => x.kind == DayItemKind.holiday && x.official);
                      final dots = items.where((x) => x.kind != DayItemKind.holiday).take(4).toList();
                      final isToday = d == today;
                      final isSel = d == selected;
                      return Padding(
                        padding: const EdgeInsets.all(1.5),
                        child: Material(
                          color: !inMonth ? p.out : (isHoliday ? p.holidayBg : p.card),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(color: isSel ? p.accent : p.line, width: isSel ? 2 : 1),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => onPick(d),
                            child: SizedBox(
                              height: 42,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: isToday ? BoxDecoration(color: p.accent, shape: BoxShape.circle) : null,
                                    child: Text(
                                      '${d.day}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isToday
                                            ? Colors.white
                                            : isHoliday
                                            ? p.holiday
                                            : (inMonth ? p.ink : p.muted.withValues(alpha: .6)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  SizedBox(
                                    height: 5,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        for (final it in dots)
                                          Container(
                                            width: 5,
                                            height: 5,
                                            margin: const EdgeInsets.symmetric(horizontal: 1),
                                            decoration: BoxDecoration(
                                              color: it.done
                                                  ? p.muted.withValues(alpha: .45)
                                                  : it.kind == DayItemKind.external
                                                  ? p.category(it.external!.feed.color)
                                                  : p.kind(it.kind),
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Drei kurze Schräglinien als Griff in der Ecke.
class _GripPainter extends CustomPainter {
  _GripPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (final o in [6.0, 11.0, 16.0]) {
      canvas.drawLine(Offset(size.width - 4, size.height - 4 - o), Offset(size.width - 4 - o, size.height - 4), paint);
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}
