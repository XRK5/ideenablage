import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'pan_zoom.dart';
import 'theme.dart';
import 'view_memory.dart';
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

/// Waagerechte Achse: die benutzten Zeitalter hintereinander, dazwischen ein fester Abstand.
/// Eine Stelle darauf zählt die Jahre von links, jeder Abstand zählt 1. So bleibt beim Zoomen stehen, was unter der Maus ist.
class _Axis {
  _Axis(World w, List<TimelineItem> items) {
    final eras = w.eras;
    final used = <String, (int, int)>{};
    for (final it in items) {
      for (final d in [it.start, ?it.end]) {
        final v = d.position(w), r = used[d.eraId];
        used[d.eraId] = r == null ? (v, v) : (math.min(r.$1, v), math.max(r.$2, v));
      }
    }
    // Zeitalter in Reihenfolge; Daten mit unbekanntem Zeitalter kommen ans Ende.
    final known = [for (final e in eras) e.id];
    for (final id in [...known.where(used.containsKey), ...used.keys.where((k) => !known.contains(k))]) {
      final (first, last) = used[id]!;
      ages.add((
        id: id,
        era: eras.where((e) => e.id == id).firstOrNull,
        first: first,
        last: last,
        years: math.max(1, last - first),
        before: total,
      ));
      total += ages.last.years;
    }
  }

  static const gap = 48.0, pad = 40.0;
  final List<({String id, Era? era, int first, int last, int years, int before})> ages = [];

  /// Alle Jahre zusammen.
  int total = 0;

  double get end => (total + ages.length - 1).toDouble();

  double at(WorldDate d, World w) {
    final i = ages.indexWhere((a) => a.id == d.eraId);
    return (ages[i].before + i + d.position(w) - ages[i].first).toDouble();
  }

  /// Wo ein Zeitalter beginnt, bei [scale] Pixeln pro Jahr.
  double left(int i, double scale) => pad + ages[i].before * scale + i * gap;

  double x(double at, double scale) {
    var i = ages.length - 1;
    while (i > 0 && at < ages[i].before + i) {
      i--;
    }
    final a = ages[i], into = at - a.before - i;
    if (into <= a.years || i == ages.length - 1) return left(i, scale) + into * scale;
    return left(i, scale) + a.years * scale + (into - a.years) * gap;
  }

  double atX(double x, double scale) {
    var i = ages.length - 1;
    while (i > 0 && x < left(i, scale)) {
      i--;
    }
    final a = ages[i], into = (x - left(i, scale)) / scale;
    if (into <= a.years || i == ages.length - 1) return a.before + i + into;
    return a.before + i + a.years + (into - a.years) * scale / gap;
  }
}

/// Ein Punkt oder Balken: Stelle auf der Achse und Spur in seiner Zeile.
class _Bar {
  _Bar(this.item, this.from, this.to, this.titleW);
  final TimelineItem item;
  final double from, to, titleW;
  int lane = 0;

  /// Lage bei [scale] Pixeln pro Jahr; [end] schließt den Titel ein.
  ({double x0, double x1, double end, bool span, bool inside}) place(_Axis axis, double scale) {
    final x0 = axis.x(from, scale);
    final x1 = math.max(item.open ? x0 + 24 : x0, axis.x(to, scale));
    final span = x1 - x0 > 4, inside = span && x1 - x0 >= titleW;
    return (x0: x0, x1: x1, end: inside ? x1 : x1 + 8 + titleW, span: span, inside: inside);
  }
}

class _Row {
  _Row(this.name, this.color);
  final String name;
  final Color color;
  final List<_Bar> bars = [];
  int lanes = 1;

  static const laneH = 34.0;
  double get height => lanes * laneH + 16;
}

/// Welt-Zeitleiste: die Geschichte der Welt nach Zeitalter und Jahr (nicht die Reihenfolge der Erzählung).
class WorldTimelinePage extends StatefulWidget {
  const WorldTimelinePage({super.key, this.onBack});

  /// Zurück zum Storyboard (Knopf links neben dem Titel).
  final VoidCallback? onBack;

  @override
  State<WorldTimelinePage> createState() => _WorldTimelinePageState();
}

/// [zoom] sind Pixel pro Jahr. Die Höhe der Zeilen bleibt beim Zoomen gleich.
class _WorldTimelinePageState extends State<WorldTimelinePage> with PanZoom {
  static const _axisH = 52.0;
  double _labelW = 150;

  /// Maßstab, bei dem alles in die Breite passt: kleiner geht es nicht. [zoom] 0 heißt „Alles zeigen“.
  double _fit = 0;

  String? _world;

  // Einmal ausgerechnet, bis sich Daten, Farben oder die Einteilung ändern; Schieben rechnet nichts neu.
  Widget? _header;
  _Axis? _axis;
  List<_Row> _rows = [];
  (double, int)? _lanesFor;

  /// Ungefähre Breite eines Buchstabens der Titel.
  double _em = 7.2;

  @override
  double get minZoom => _fit;
  @override
  double get maxZoom => math.max(400, _fit);

  @override
  Offset toWorld(Offset local) => Offset(_axis!.atX(local.dx - pan.dx - _labelW, zoom), local.dy - pan.dy);
  @override
  Offset fromWorld(Offset world) => Offset(_axis!.x(world.dx, zoom) + _labelW, world.dy);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _header = null;
  }

  void _showAll() {
    zoom = 0;
    pan = Offset.zero;
  }

  /// Beim Ziehen nicht auch noch die Idee öffnen, auf der es begann.
  bool _dragged = false;

  void _up(PointerEvent ev) {
    _dragged = !pointerUp(ev);
    scheduleMicrotask(() => _dragged = false);
  }

  void _load(AppStore store, World w, List<TimelineItem> items, bool narrow) {
    final p = Palette.of(context);
    final byType = ViewMemory.of(store).timelineByType;
    _em = MediaQuery.textScalerOf(context).scale(12) * .6;
    final axis = _axis = _Axis(w, items);
    final rows = <String, _Row>{};
    for (final it in items) {
      final String name;
      final Color color;
      if (byType) {
        final t = store.typeOf(it.entry);
        name = t?.name ?? tr('Ohne Typ');
        color = t == null ? p.muted : typeColor(context, t);
      } else {
        final c = store.category(it.entry.categoryId);
        name = c?.name ?? tr('Ohne Kategorie');
        color = c == null ? p.muted : p.category(c.color);
      }
      final from = axis.at(it.start, w);
      final to = it.open ? axis.end : (it.end == null ? from : axis.at(it.end!, w));
      final titleW = math.min(it.entry.title.length * _em, _titleMax(narrow)) + 18;
      (rows[name] ??= _Row(name, color)).bars.add(_Bar(it, from, to, titleW));
    }
    _rows = rows.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    for (final r in _rows) {
      r.bars.sort((a, b) => a.from.compareTo(b.from));
    }
    _lanesFor = null;
  }

  static double _titleMax(bool narrow) => narrow ? 200 : 400;

  /// Alles in die Breite, samt Titeln. Lange Titel am Rand dürfen es höchstens auf die Hälfte stauchen.
  double _fitScale(double width) {
    final axis = _axis!;
    final room = math.max(200.0, width - axis.left(axis.ages.length - 1, 0) - 24);
    final full = room / axis.total;
    var best = full;
    for (final r in _rows) {
      for (final b in r.bars) {
        final pos = b.place(axis, best);
        if (pos.end <= width - 12 || pos.x1 <= _Axis.pad) continue;
        // Um so viel ragt der Titel heraus; die festen Abstände schrumpfen nicht mit.
        final fixed = axis.x(b.to, 0);
        best = math.max(full / 2, math.min(best, (width - 12 - (pos.end - pos.x1) - fixed) / math.max(1, (pos.x1 - fixed) / best)));
      }
    }
    return best.clamp(.01, 400).toDouble();
  }

  /// Verteilt jede Zeile auf Spuren, damit sich nichts überdeckt (Titel brauchen Platz). Nur alle paar Zoomstufen
  /// neu, damit beim Zoomen nicht ständig alles springt: Was enger passt, passt auch weiter auseinander.
  void _placeLanes() {
    final level = (math.log(zoom / _fit) / math.log(1.25) + 1e-6).floor();
    if (_lanesFor == (_fit, level)) return;
    _lanesFor = (_fit, level);
    final scale = _fit * math.pow(1.25, level);
    for (final r in _rows) {
      final ends = <double>[];
      for (final b in r.bars) {
        final pos = b.place(_axis!, scale);
        b.lane = ends.indexWhere((e) => e <= pos.x0);
        if (b.lane < 0) {
          b.lane = ends.length;
          ends.add(0);
        }
        ends[b.lane] = pos.end + 12;
      }
      r.lanes = math.max(1, ends.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final w = store.currentWorld;
    final seen = ViewMemory.of(store).canvas;
    if (_world != w.id) {
      _world = w.id;
      final v = seen['timeline:${w.id}'];
      pan = v?.pan ?? Offset.zero;
      zoom = v?.zoom ?? 0;
      _header = null;
    }
    if (_header == null) {
      final items = timelineItems(store, w.id);
      _labelW = narrow ? 104 : 150;
      if (items.isEmpty) {
        _axis = null;
      } else {
        _load(store, w, items, narrow);
      }
      _header = _buildHeader(context, store, w, items.length, narrow);
    }

    return Focus(
      autofocus: true,
      onKeyEvent: (_, ev) => _axis == null ? KeyEventResult.ignored : panZoomKey(ev, _showAll),
      child: Scaffold(
        backgroundColor: p.ground,
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header!,
          Divider(height: 1, color: p.line),
          Expanded(
            child: _axis == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        tr('Noch nichts auf der Zeitleiste. Gib einem Ereignis ein Weltdatum oder einer Figur Geburt und Tod.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted),
                      ),
                    ),
                  )
                : LayoutBuilder(builder: (context, box) {
                    view = box.biggest;
                    // Ganz herausgezoomt bleibt „Alles zeigen“, auch wenn das Fenster größer oder kleiner wird.
                    final all = zoom <= _fit * 1.0001;
                    _fit = _fitScale(view.width - _labelW);
                    zoom = all ? _fit : math.max(zoom, _fit);
                    _placeLanes();
                    pan = _inside(pan);
                    seen['timeline:${w.id}'] = (pan: pan, zoom: all ? 0 : zoom);
                    return _chart(context, w);
                  }),
          ),
        ]),
      ),
    );
  }

  /// Nicht weiter schieben, als es etwas zu sehen gibt.
  Offset _inside(Offset o) {
    var width = _axis!.x(_axis!.end, zoom) + _Axis.pad, height = 24.0;
    for (final r in _rows) {
      height += r.height;
      for (final b in r.bars) {
        width = math.max(width, b.place(_axis!, zoom).end + 12);
      }
    }
    return Offset(
      o.dx.clamp(math.min(0, view.width - _labelW - width), 0).toDouble(),
      o.dy.clamp(math.min(0, view.height - _axisH - height), 0).toDouble(),
    );
  }

  Widget _buildHeader(BuildContext context, AppStore store, World w, int count, bool narrow) {
    final p = Palette.of(context);
    final memory = ViewMemory.of(store);
    return Padding(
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
              : tr('{0} Einträge mit Weltdatum · Zeitalter: {1}', {'0': count, '1': w.eras.map((e) => e.name).join(' → ')}),
          style: TextStyle(fontSize: 13, color: p.muted),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            onPressed: () => showErasDialog(context, w),
            icon: const Icon(Icons.hourglass_empty, size: 18),
            label: Text(tr('Zeitalter')),
          ),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(tr('Nach Kategorie'))),
              ButtonSegment(value: true, label: Text(tr('Nach Typ'))),
            ],
            selected: {memory.timelineByType},
            onSelectionChanged: (v) => setState(() {
              memory.timelineByType = v.first;
              _header = null;
            }),
          ),
          if (count > 0) ZoomButtons(onZoom: zoomBy, onFit: () => setState(_showAll)),
        ]),
      ]),
    );
  }

  Widget _chart(BuildContext context, World w) {
    final p = Palette.of(context);
    final width = view.width - _labelW, height = view.height - _axisH;

    // Nur was im Fenster liegt, wird überhaupt angelegt.
    final names = <Widget>[], bars = <Widget>[];
    var top = pan.dy;
    for (final r in _rows) {
      final y = top;
      top += r.height;
      if (top < 0 || y > height) continue;
      final line = Positioned(left: 0, right: 0, top: y, height: 1, child: ColoredBox(color: p.line));
      names
        ..add(line)
        ..add(Positioned(
          left: _labelW > 120 ? 16 : 12,
          right: 4,
          top: y + 8,
          height: _Row.laneH,
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: r.color, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text(r.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: p.ink))),
          ]),
        ));
      bars.add(line);
      for (final b in r.bars) {
        final by = y + 8 + b.lane * _Row.laneH;
        if (by > height || by + _Row.laneH < 0) continue;
        final pos = b.place(_axis!, zoom);
        if (pos.end + pan.dx < 0 || pos.x0 + pan.dx - 6 > width) continue;
        bars.add(_bar(context, w, r.color, b, pos, by, width));
      }
    }
    final ages = <Widget>[], years = <Widget>[], lines = <Widget>[];
    for (final (i, a) in _axis!.ages.indexed) {
      final x0 = _axis!.left(i, zoom) + pan.dx, x1 = x0 + a.years * zoom;
      final name = a.era?.name ?? tr('Ohne Zeitalter');
      // Kurze Zeitalter bekommen Platz für ihren Namen, soweit das nächste ihn lässt.
      final next = i + 1 < _axis!.ages.length ? x1 + _Axis.gap - 18 : double.infinity;
      final wide = math.max(x1 + 12, math.min(x0 + 10 + name.length * _em, next));
      if (wide + 44 < 0 || x0 - 44 > width) continue;
      // Der Name bleibt am linken Rand stehen, solange das Zeitalter zu sehen ist.
      final left = math.max(x0 - 12, -11.0), right = math.min(wide, width + 11);
      if (right > left) {
        ages.add(Positioned(
          left: left,
          top: 6,
          width: right - left,
          height: 22,
          child: Tooltip(
            message: name,
            child: Container(
              padding: EdgeInsets.only(left: x0 - 12 < -11 ? 19 : 8, right: 8),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(color: p.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(99)),
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accentText)),
            ),
          ),
        ));
      }
      void mark(int y) {
        final x = x0 + (y - a.first) * zoom;
        if (x < -44 || x > width + 44) return;
        final short = a.era?.short ?? '';
        years.add(Positioned(
          left: x - 44,
          top: 32,
          width: 88,
          child: Text('${a.era?.backwards == true ? -y : y}${short.isEmpty ? '' : ' $short'}',
              maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: p.muted)),
        ));
        if (top > 0) {
          lines.add(Positioned(
            left: x,
            top: 0,
            width: 1,
            height: math.min(top, height),
            child: ColoredBox(color: p.line.withValues(alpha: .6)),
          ));
        }
      }

      final step = _niceStep(90 / zoom);
      final first = (math.max(a.first, a.first + (-44 - x0) / zoom) / step).ceil() * step;
      final last = math.min(a.last, a.first + (width + 44 - x0) / zoom);
      if ((a.first / step).ceil() * step > a.last) mark(a.first); // kurzes Zeitalter ohne runde Zahl
      for (var y = first; y <= last; y += step) {
        mark(y);
      }
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: pointerDown,
      onPointerMove: (ev) {
        final delta = pointerMove(ev);
        if (delta != null) setState(() => pan += delta);
      },
      onPointerUp: _up,
      onPointerCancel: _up,
      onPointerSignal: pointerSignal,
      onPointerPanZoomStart: padStart,
      onPointerPanZoomUpdate: padUpdate,
      child: Stack(children: [
        Positioned(left: _labelW, top: 0, right: 0, height: _axisH, child: ClipRect(child: Stack(clipBehavior: Clip.none, children: [...ages, ...years]))),
        Positioned(left: 0, top: _axisH, width: _labelW, bottom: 0, child: ClipRect(child: Stack(clipBehavior: Clip.none, children: names))),
        Positioned(
          left: _labelW,
          top: _axisH,
          right: 0,
          bottom: 0,
          child: ClipRect(child: Stack(clipBehavior: Clip.none, children: [...lines, ...bars])),
        ),
      ]),
    );
  }

  Widget _bar(BuildContext context, World w, Color color, _Bar b, ({double x0, double x1, double end, bool span, bool inside}) pos, double top, double width) {
    final p = Palette.of(context);
    final it = b.item;
    final x0 = pos.x0 + pan.dx, x1 = pos.x1 + pan.dx;
    // Von langen Balken nur das sichtbare Stück (mit etwas Rand für die runden Enden).
    final left = math.min(math.max(x0, -14.0), x1), right = math.max(math.min(x1, width + 14), left);
    double alpha(double x) => .35 - .31 * (x - x0) / math.max(1, x1 - x0);
    final title = Text(it.entry.title, maxLines: 1, overflow: pos.inside ? TextOverflow.clip : TextOverflow.ellipsis,
        softWrap: false, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink));
    final when = it.end == null
        ? (it.open ? '${it.start.format(w)} – …' : it.start.format(w))
        : '${it.start.format(w)} – ${it.end!.format(w)}';
    return Positioned(
      key: ValueKey(it.entry.id),
      left: pos.span ? left : x0 - 6,
      top: top,
      height: 26,
      child: Tooltip(
        message: '${it.entry.title}\n$when',
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: () {
            if (!_dragged) openEntry(context, it.entry);
          },
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (pos.span)
              Container(
                width: right - left,
                height: 22,
                // Ragt der Balken links hinaus, bleibt sein Titel am Rand stehen.
                padding: EdgeInsets.only(left: math.max(x0, 0) - left + 8, right: 8),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: it.open ? null : color.withValues(alpha: .25),
                  gradient: it.open
                      ? LinearGradient(colors: [color.withValues(alpha: alpha(left)), color.withValues(alpha: alpha(right))])
                      : null,
                  border: it.open ? Border(left: BorderSide(color: color, width: 3)) : Border.all(color: color),
                  borderRadius: it.open ? null : BorderRadius.circular(99),
                ),
                child: pos.inside ? title : null,
              )
            else
              Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: p.card, width: 2))),
            if (!pos.inside) ...[
              const SizedBox(width: 6),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: _titleMax(_labelW < 120)), child: title),
            ],
          ]),
        ),
      ),
    );
  }

  /// Abstand der Jahresmarken: 1, 2, 5, 10, 20, 50 …, mindestens [want] Jahre.
  static int _niceStep(double want) {
    var step = 1;
    while (true) {
      for (final m in [1, 2, 5]) {
        if (step * m >= want) return step * m;
      }
      step *= 10;
    }
  }
}
