import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Eintrag auf der Welt-Zeitleiste: Ereignis (Punkt oder Spanne) oder Lebensbalken einer Figur.
class TimelineItem {
  TimelineItem(this.entry, this.start, this.end, {this.open = false});
  final Entry entry;
  final WorldDate start;
  final WorldDate? end;

  /// Figur ohne Tod: Lebensbalken läuft bis zum jüngsten Datum der Zeitleiste.
  final bool open;
}

/// Ideen einer Welt mit Weltdatum: das erste ausgefüllte Datumsfeld ist der Beginn, das nächste das Ende.
List<TimelineItem> timelineItems(AppStore store, String worldId) {
  final out = <TimelineItem>[];
  for (final e in store.worldEntries(worldId)) {
    final t = store.typeOf(e);
    if (t == null) continue;
    final dates = [
      for (final f in t.fields.where((f) => f.kind == FieldKind.worldDate)) ?WorldDate.parse(e.fieldText(f.id)),
    ];
    if (dates.isEmpty) continue;
    final open = dates.length == 1 && t.id == 'figur' && WorldDate.parse(e.fieldText('geburt')) != null;
    out.add(TimelineItem(e, dates.first, dates.length > 1 ? dates[1] : null, open: open));
  }
  return out;
}

enum _Rows { category, type }

/// Welt-Zeitleiste: die Geschichte der Welt nach Zeitalter und Jahr (nicht die Reihenfolge der Erzählung).
class WorldTimelinePage extends StatefulWidget {
  const WorldTimelinePage({super.key, this.onBack});

  /// Zurück zum Storyboard (Knopf links neben dem Titel).
  final VoidCallback? onBack;

  @override
  State<WorldTimelinePage> createState() => _WorldTimelinePageState();
}

class _WorldTimelinePageState extends State<WorldTimelinePage> {
  _Rows rows = _Rows.category;

  /// Pixel pro Jahr (null = so, dass alles in die Breite passt).
  double? scale;
  final _h = ScrollController();

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final w = store.currentWorld;
    final items = timelineItems(store, w.id);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (widget.onBack != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(tooltip: tr('Zurück (Esc)'), onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
            ),
          Expanded(
            child: Text(tr('Welt-Zeitleiste'), style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          w.eras.isEmpty
              ? tr('Lege zuerst die Zeitalter deiner Welt fest.')
              : tr('{0} Einträge mit Weltdatum · Zeitalter: {1}', {'0': items.length, '1': w.eras.map((e) => e.name).join(' → ')}),
          style: TextStyle(fontSize: 13, color: p.muted),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            onPressed: () async {
              await showErasDialog(context, w);
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.hourglass_empty, size: 18),
            label: Text(tr('Zeitalter')),
          ),
          SegmentedButton<_Rows>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: _Rows.category, label: Text(tr('Nach Kategorie'))),
              ButtonSegment(value: _Rows.type, label: Text(tr('Nach Typ'))),
            ],
            selected: {rows},
            onSelectionChanged: (v) => setState(() => rows = v.first),
          ),
          IconButton(
            tooltip: tr('Verkleinern'),
            onPressed: items.isEmpty ? null : () => setState(() => scale = (_scaleNow / 1.5).clamp(.01, 400)),
            icon: const Icon(Icons.remove),
          ),
          IconButton(
            tooltip: tr('Vergrößern'),
            onPressed: items.isEmpty ? null : () => setState(() => scale = (_scaleNow * 1.5).clamp(.01, 400)),
            icon: const Icon(Icons.add),
          ),
          if (scale != null)
            TextButton(onPressed: () => setState(() => scale = null), child: Text(tr('Alles zeigen'))),
        ]),
      ]),
    );

    Widget body;
    if (items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tr('Noch nichts auf der Zeitleiste. Gib einem Ereignis ein Weltdatum oder einer Figur Geburt und Tod.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted),
          ),
        ),
      );
    } else {
      body = LayoutBuilder(builder: (context, c) => _chart(context, store, w, items, c.maxWidth));
    }

    return Scaffold(
      backgroundColor: p.ground,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        Divider(height: 1, color: p.line),
        Expanded(child: body),
      ]),
    );
  }

  double _scaleNow = 1;

  static const _labelW = 150.0, _laneH = 34.0, _eraGap = 48.0, _pad = 40.0, _tail = 150.0;

  static double _textW(String t) => t.length * 7.2 + 18;

  Widget _chart(BuildContext context, AppStore store, World w, List<TimelineItem> items, double width) {
    final p = Palette.of(context);
    // Zeitalter in Reihenfolge; Daten mit unbekanntem Zeitalter kommen ans Ende.
    final eraIds = [for (final e in w.eras) e.id];
    final used = <String, (int, int)>{};
    void note(WorldDate d) {
      final r = used[d.eraId];
      final v = d.position(w);
      used[d.eraId] = r == null ? (v, v) : (math.min(r.$1, v), math.max(r.$2, v));
    }

    for (final it in items) {
      note(it.start);
      if (it.end != null) note(it.end!);
    }
    final order = [...eraIds.where(used.containsKey), ...used.keys.where((k) => !eraIds.contains(k))];
    final totalYears = order.fold<int>(0, (a, k) => a + math.max(1, used[k]!.$2 - used[k]!.$1));
    final avail = math.max(200.0, width - _labelW - _pad * 2 - _tail - _eraGap * (order.length - 1));
    _scaleNow = scale ?? (avail / totalYears).clamp(.01, 400);
    final s = _scaleNow;
    final eraStart = <String, double>{};
    var x = _pad;
    for (final k in order) {
      eraStart[k] = x;
      x += math.max(1, used[k]!.$2 - used[k]!.$1) * s + _eraGap;
    }
    final lastX = x - _eraGap;
    final contentW = lastX + _pad + _tail;
    double xOf(WorldDate d) => (eraStart[d.eraId] ?? _pad) + (d.position(w) - (used[d.eraId]?.$1 ?? d.position(w))) * s;

    // Zeilen
    final groups = <String, List<TimelineItem>>{};
    final rowColor = <String, Color>{};
    for (final it in items) {
      String key;
      Color color;
      if (rows == _Rows.category) {
        final c = store.category(it.entry.categoryId);
        key = c?.name ?? tr('Ohne Kategorie');
        color = c == null ? p.muted : p.category(c.color);
      } else {
        final t = store.typeOf(it.entry);
        key = t?.name ?? tr('Ohne Typ');
        color = t == null ? p.muted : typeColor(context, t);
      }
      groups.putIfAbsent(key, () => []).add(it);
      rowColor[key] = color;
    }
    final rowKeys = groups.keys.toList()..sort();

    // Pro Zeile Spuren verteilen, damit sich nichts überdeckt (Titel braucht Platz).
    final placed = <String, List<(TimelineItem, int, double, double)>>{};
    final laneCount = <String, int>{};
    for (final k in rowKeys) {
      final list = groups[k]!..sort((a, b) => xOf(a.start).compareTo(xOf(b.start)));
      final ends = <double>[];
      final out = <(TimelineItem, int, double, double)>[];
      for (final it in list) {
        final x0 = xOf(it.start);
        final x1 = it.open ? math.max(x0 + 24, lastX) : (it.end == null ? x0 : math.max(x0, xOf(it.end!)));
        final inside = x1 - x0 >= _textW(it.entry.title);
        final need = (x1 - x0 > 4 && inside ? x1 : x1 + 8 + _textW(it.entry.title)) + 12;
        var lane = ends.indexWhere((e) => e <= x0);
        if (lane < 0) {
          lane = ends.length;
          ends.add(need);
        } else {
          ends[lane] = need;
        }
        out.add((it, lane, x0, x1));
      }
      placed[k] = out;
      laneCount[k] = math.max(1, ends.length);
    }

    const axisH = 52.0;
    final rowsH = rowKeys.fold<double>(0, (a, k) => a + laneCount[k]! * _laneH + 16);

    final labels = Column(children: [
      const SizedBox(height: axisH),
      for (final k in rowKeys)
        Container(
          height: laneCount[k]! * _laneH + 16,
          width: _labelW,
          padding: const EdgeInsets.only(left: 16, top: 8),
          alignment: Alignment.topLeft,
          decoration: BoxDecoration(border: Border(top: BorderSide(color: p.line))),
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: rowColor[k], shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text(k, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: p.ink))),
          ]),
        ),
    ]);

    final children = <Widget>[];
    // Zeitalter-Bänder oben
    for (final k in order) {
      final era = w.era(k);
      final x0 = eraStart[k]!;
      final wid = math.max(1, used[k]!.$2 - used[k]!.$1) * s;
      children.add(Positioned(
        left: x0 - 12,
        top: 6,
        width: wid + 24,
        height: 22,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(color: p.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(99)),
          child: Text(era?.name ?? tr('Ohne Zeitalter'),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accentText)),
        ),
      ));
      // Jahresmarken
      final span = math.max(1, used[k]!.$2 - used[k]!.$1);
      final step = _niceStep(span, wid);
      final first = (used[k]!.$1 / step).ceil() * step;
      for (var y = first; y <= used[k]!.$2; y += step) {
        final tx = x0 + (y - used[k]!.$1) * s;
        children.add(Positioned(
          left: tx - 30,
          top: 32,
          width: 60,
          child: Text('${era?.backwards == true ? -y : y}${era == null || era.short.isEmpty ? '' : ' ${era.short}'}',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: p.muted)),
        ));
        children.add(Positioned(left: tx, top: axisH - 4, width: 1, height: rowsH + 4, child: ColoredBox(color: p.line.withValues(alpha: .6))));
      }
    }
    // Einträge
    var top = axisH;
    for (final k in rowKeys) {
      children.add(Positioned(left: 0, right: 0, top: top, height: 1, child: ColoredBox(color: p.line)));
      for (final (it, lane, x0, x1) in placed[k]!) {
        final y = top + 8 + lane * _laneH;
        final color = rowColor[k]!;
        final span = x1 - x0 > 4;
        final inside = span && x1 - x0 >= _textW(it.entry.title);
        final tip = it.end == null
            ? (it.open ? '${it.start.format(w)} – …' : it.start.format(w))
            : '${it.start.format(w)} – ${it.end!.format(w)}';
        children.add(Positioned(
          left: x0 - (span ? 0 : 6),
          top: y,
          height: 26,
          child: Tooltip(
            message: '${it.entry.title}\n$tip',
            child: InkWell(
              borderRadius: BorderRadius.circular(99),
              onTap: () => openEntry(context, it.entry),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (span) ...[
                  Container(
                    width: x1 - x0,
                    height: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: it.open ? null : color.withValues(alpha: .25),
                      gradient: it.open
                          ? LinearGradient(colors: [color.withValues(alpha: .35), color.withValues(alpha: .04)])
                          : null,
                      border: it.open ? Border(left: BorderSide(color: color, width: 3)) : Border.all(color: color),
                      borderRadius: it.open ? null : BorderRadius.circular(99),
                    ),
                    child: inside
                        ? Text(it.entry.title, maxLines: 1, overflow: TextOverflow.clip,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink))
                        : null,
                  ),
                  if (!inside) ...[
                    const SizedBox(width: 6),
                    Text(it.entry.title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink)),
                  ],
                ] else ...[
                  Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: p.card, width: 2))),
                  const SizedBox(width: 6),
                  Text(it.entry.title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink)),
                ],
              ]),
            ),
          ),
        ));
      }
      top += laneCount[k]! * _laneH + 16;
    }

    return SingleChildScrollView(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        labels,
        Expanded(
          child: Scrollbar(
            controller: _h,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: math.max(contentW, 300), height: top + 24, child: Stack(clipBehavior: Clip.none, children: children)),
            ),
          ),
        ),
      ]),
    );
  }

  /// Abstand der Jahresmarken: 1, 2, 5, 10, 20, 50 … so, dass etwa alle 90 Pixel eine Marke steht.
  int _niceStep(int span, double width) {
    final want = math.max(1, span * 90 / math.max(width, 1));
    var step = 1;
    while (true) {
      for (final m in [1, 2, 5]) {
        if (step * m >= want) return step * m;
      }
      step *= 10;
    }
  }
}
