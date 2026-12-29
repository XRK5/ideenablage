import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../map_assets.dart';
import '../models.dart';
import '../worldbuilding.dart';
import 'map_art.dart';
import 'map_editor.dart';
import 'map_legend.dart';
import 'map_look.dart';
import 'map_pins.dart';
import 'map_tools.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Was die Einstellungen zusätzlich von der Seite brauchen.
abstract interface class MapPanelHost implements MapToolHost {
  /// Feld für den Text der markierten Schrift.
  FocusNode get textFocus;
  void choosePin(PinChoice what);
  void pinSymbol(MapPin pin);
  void pinDetail(MapPin pin);
  void linkRealm(MapRealm realm);
  void addOwnStamp();
}

enum PinChoice { place, idea, map }

/// Symbol eines Werkzeugs. Den Pfeil für „Auswählen“ gibt es in der Symbolschrift nicht, er wird gezeichnet.
class MapToolIcon extends StatelessWidget {
  const MapToolIcon(this.tool, {super.key, this.size = 19, required this.color});
  final MapTool tool;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => tool == MapTool.select
      ? CustomPaint(size: Size.square(size), painter: _ArrowPainter(color))
      : Icon(toolFace(tool).$1, size: size, color: color);
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final k = s.width / 24;
    c.drawPath(
      Path()..addPolygon([for (final (x, y) in const [(6.0, 3.0), (19.0, 13.2), (12.9, 13.9), (16.2, 20.6), (13.6, 21.8), (10.4, 15.1), (6.0, 19.2)]) Offset(x * k, y * k)], true),
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.color != color;
}

(IconData, String, String) toolFace(MapTool t) => switch (t) {
  MapTool.select => (Icons.near_me_outlined, tr('Auswählen'), tr('Antippen zum Auswählen, ziehen zum Verschieben. Mit Umschalt mehrere markieren.')),
  MapTool.land => (Icons.landscape_outlined, tr('Land'), tr('Über das Meer malen fügt Land an. Die Küste zeichnet die App selbst.')),
  MapTool.terrain => (Icons.brush_outlined, tr('Gelände'), tr('Auf das Land malen. Gelände endet immer an der Küste.')),
  MapTool.line => (Icons.route_outlined, tr('Linie'), tr('Punkte antippen, Doppelklick beendet. Alle Punkte lassen sich später verschieben.')),
  MapTool.scatter => (Icons.grain, tr('Streuen'), tr('Ziehen verteilt viele Stempel auf einmal.')),
  MapTool.stamp => (Icons.approval_outlined, tr('Stempel'), tr('Stempel wählen und auf die Karte tippen.')),
  MapTool.realm => (Icons.flag_outlined, tr('Reich'), tr('Grenzpunkte antippen, Doppelklick beendet. Nochmal antippen öffnet die Idee.')),
  MapTool.text => (Icons.title, tr('Schrift'), tr('Auf die Karte tippen und schreiben. Die Punkte biegen den Text.')),
  MapTool.pin => (Icons.add_location_alt_outlined, tr('Pin'), tr('Auf die Karte tippen, dann Idee oder Detailkarte wählen.')),
};

(IconData, String) layerFace(MapLayer l) => switch (l) {
  MapLayer.texts => (Icons.title, tr('Schrift')),
  MapLayer.pins => (Icons.place_outlined, tr('Pins')),
  MapLayer.legend => (Icons.straighten, tr('Legende')),
  MapLayer.stamps => (Icons.approval_outlined, tr('Stempel')),
  MapLayer.lines => (Icons.route_outlined, tr('Flüsse und Wege')),
  MapLayer.realms => (Icons.flag_outlined, tr('Reiche')),
};

String styleName(MapStyle s) => switch (s) {
  MapStyle.parchment => tr('Pergament'),
  MapStyle.color => tr('Farbig'),
  MapStyle.ink => tr('Tusche'),
  MapStyle.blueprint => tr('Blaupause'),
};

// ---- Bausteine ----

class PanelTitle extends StatelessWidget {
  const PanelTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Palette.of(context).ink),
  );
}

class PanelNote extends StatelessWidget {
  const PanelNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: TextStyle(fontSize: 13, color: Palette.of(context).muted));
}

/// Knopf im Einstellungsfeld; [on] = gewählt.
class PanelButton extends StatelessWidget {
  const PanelButton({super.key, required this.child, required this.onTap, this.on = false, this.primary = false, this.height = 38, this.tip, this.padding = const EdgeInsets.symmetric(horizontal: 8)});
  final Widget child;
  final VoidCallback? onTap;
  final bool on, primary;
  final double height;
  final String? tip;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final color = primary ? Colors.white : on ? p.accentText : p.ink;
    final w = Semantics(
      button: true,
      selected: on,
      child: Material(
        color: primary ? p.accent : on ? p.hover : p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: on || primary ? p.accent : p.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: height,
            padding: padding,
            alignment: Alignment.center,
            child: IconTheme.merge(
              data: IconThemeData(size: 18, color: onTap == null ? p.muted : color),
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 13, color: onTap == null ? p.muted : color),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
    return tip == null ? w : Tooltip(message: tip, child: w);
  }

  static Widget icon(IconData i, String label, VoidCallback? onTap, {bool primary = false}) => PanelButton(
    onTap: onTap,
    primary: primary,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [Icon(i), const SizedBox(width: 6), Flexible(child: Text(label))],
    ),
  );
}

/// Gleich breite Felder in Spalten.
class PanelGrid extends StatelessWidget {
  const PanelGrid(this.columns, this.children, {super.key, this.gap = 7});
  final int columns;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    spacing: gap,
    children: [
      for (var i = 0; i < children.length; i += columns)
        Row(
          spacing: gap,
          children: [
            for (var c = 0; c < columns; c++) Expanded(child: i + c < children.length ? children[i + c] : const SizedBox.shrink()),
          ],
        ),
    ],
  );
}

class PanelSlider extends StatelessWidget {
  const PanelSlider({super.key, required this.label, required this.value, required this.min, required this.max, required this.show, required this.onChanged, this.onEnd});
  final String label, show;
  final double value, min, max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: p.ink))),
            Text(show, style: TextStyle(fontSize: 13, color: p.muted)),
          ],
        ),
        SizedBox(
          height: 26,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              activeTrackColor: p.accent,
              inactiveTrackColor: p.line,
              thumbColor: p.accent,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(value: value.clamp(min, max).toDouble(), min: min, max: max, label: label, onChanged: onChanged, onChangeEnd: (_) => onEnd?.call()),
          ),
        ),
      ],
    );
  }
}

class PanelSwitch extends StatelessWidget {
  const PanelSwitch(this.label, this.value, this.onChanged, {super.key});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onChanged == null ? null : () => onChanged!(!value),
    borderRadius: BorderRadius.circular(6),
    child: SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: Palette.of(context).ink))),
          Transform.scale(scale: .85, alignment: Alignment.centerRight, child: Switch(value: value, onChanged: onChanged)),
        ],
      ),
    ),
  );
}

class PanelColors extends StatelessWidget {
  const PanelColors({super.key, required this.colors, required this.value, required this.onPick});
  final List<int> colors;
  final int value;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 7,
    children: [
      for (final c in colors)
        SizedBox(
          width: 38,
          child: PanelButton(
            on: c == value,
            onTap: () => onPick(c),
            padding: EdgeInsets.zero,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: Colors.black26)),
            ),
          ),
        ),
    ],
  );
}

/// Ein oder mehrere Stempel als Knopf, gezeichnet wie auf der Karte.
class StampTile extends StatelessWidget {
  const StampTile({super.key, required this.ids, required this.name, required this.on, required this.onTap, required this.look, this.plain = false, this.size = 52});
  final List<String> ids;
  final String name;
  final bool on, plain;
  final VoidCallback onTap;
  final MapLook look;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: on,
        label: name,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              // Untergrund wie das Land der Karte, damit auch helle Striche zu sehen sind.
              color: on ? look.land : Color.lerp(look.land, look.halo, .45),
              border: Border.all(color: on ? p.accent : p.line, width: on ? 2.5 : 1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: CustomPaint(painter: _StampPainter(ids, look, plain)),
          ),
        ),
      ),
    );
  }
}

class _StampPainter extends CustomPainter {
  _StampPainter(this.ids, this.look, this.plain);
  final List<String> ids;
  final MapLook look;
  final bool plain;

  @override
  void paint(Canvas c, Size s) {
    final lib = StampLibrary.loaded;
    if (lib == null) return;
    final show = ids.toSet().take(3).toList(), k = show.length == 1 ? 1.0 : .68;
    for (var i = 0; i < show.length; i++) {
      final art = lib[show[i]]!, side = s.width * k;
      c.save();
      if (show.length > 1) c.translate((s.width - side) * (i / (show.length - 1)), (s.height - side) * (i == 1 && show.length == 3 ? 0 : 1));
      art.paint(c, side, StampLibrary.colors(show[i], look, plain: plain));
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_StampPainter old) => old.look != look || old.plain != plain || !identical(old.ids, ids);
}

// ---- Einstellungen je Werkzeug ----

class MapPanel extends StatelessWidget {
  const MapPanel({super.key, required this.ed, required this.host, this.title = true});
  final MapEditor ed;
  final MapPanelHost host;

  /// Überschrift mit anzeigen (am Handy steht sie schon im Kopf des Blatts).
  final bool title;
  Widget heading(BuildContext context) => _content(context).first;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ed,
    builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 11, children: _content(context).skip(title ? 0 : 1).toList()),
  );

  MapSettings get _set => ed.set;
  WorldMap get _map => ed.map;
  MapLook get _look => MapLook.of(_map.style);
  void _pick(VoidCallback f) {
    f();
    ed.notify();
  }

  List<Widget> _content(BuildContext context) {
    final x = ed.one;
    final shared = const {MapTool.select, MapTool.line, MapTool.realm, MapTool.text, MapTool.pin}.contains(ed.tool);
    if (shared && x is MapLine) return _line(x);
    if (shared && x is MapRealm) return _realm(context, x);
    if (shared && x is MapText) return _text(x);
    if (shared && x is MapPin) return _pin(context, x);
    return switch (ed.tool) {
      MapTool.select => ed.sel.isEmpty ? _mapPanel() : _marked(),
      MapTool.land => _land(),
      MapTool.terrain => _terrain(context),
      MapTool.line => _line(null),
      MapTool.scatter => _scatter(),
      MapTool.stamp => _stamp(context),
      MapTool.realm => _realm(context, null),
      MapTool.text => _text(null),
      MapTool.pin => _pin(context, null),
    };
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> set, {String? show, VoidCallback? end}) =>
      PanelSlider(label: label, value: value, min: min, max: max, show: show ?? '${value.round()}', onChanged: set, onEnd: end ?? ed.endMerge);

  Widget _brush(double value, ValueChanged<double> set) => _slider(tr('Pinselgröße'), value, 10, 250, (v) => _pick(() => set(v)));

  Widget _delete() => PanelButton.icon(Icons.delete_outline, tr('Löschen'), ed.deleteSelected);

  Widget _seg<T>(List<(T, String)> all, T now, ValueChanged<T> pick, {int columns = 2}) => PanelGrid(columns, [
    for (final (v, name) in all) PanelButton(on: v == now, onTap: () => pick(v), child: Text(name)),
  ]);

  /// Nichts markiert: Maßstab und Legende der Karte.
  List<Widget> _mapPanel() {
    final l = _map.legend;
    void set(MapLegend Function(MapLegend l) f, {String? merge}) => ed.edit(() {
      _map.legend = f(l ?? defaultLegend(_map.kind).copyWith(legend: false, scale: false));
      if (!_map.layers.visible(MapLayer.legend)) _map.layers = _map.layers.toggleHidden(MapLayer.legend);
    }, merge: merge);
    return [
      PanelTitle(_map.name),
      PanelNote(tr('Nichts markiert')),
      PanelSwitch(tr('Legende'), l?.legend ?? false, (v) => set((l) => l.copyWith(legend: v))),
      PanelSwitch(tr('Maßstab'), l?.scale ?? false, (v) => set((l) => l.copyWith(scale: v))),
      if (l?.scale ?? false) ...[
        PanelNote(tr('So breit ist die ganze Karte:')),
        Row(
          spacing: 7,
          children: [
            Expanded(
              child: _Field(
                key: ValueKey('breite-${_map.id}'),
                value: mapNumber(l!.width),
                hint: '600',
                number: true,
                onChanged: (v) {
                  final n = double.tryParse(v.replaceAll(',', '.').trim());
                  if (n != null && n > 0) set((l) => l.copyWith(width: n), merge: 'breite');
                },
              ),
            ),
            Expanded(
              child: _Field(key: ValueKey('einheit-${_map.id}'), value: l.unit, hint: tr('Meilen'), onChanged: (v) => set((l) => l.copyWith(unit: v.trim()), merge: 'einheit')),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _marked() {
    final all = ed.selected, stamps = all.whereType<MapStamp>().toList(), one = all.length == 1;
    final s = stamps.firstOrNull;
    final style = _map.chosenStyle == null ? 0 : mapInks.first;
    return [
      PanelTitle(one && s != null ? (s.ownImage != null ? tr('Eigenes Bild') : MapEditor.stampName(s.asset)) : tr('Auswahl')),
      PanelNote(stamps.length == all.length ? (one ? tr('1 Stempel markiert') : tr('{0} Stempel markiert', {'0': all.length})) : tr('{0} Teile markiert', {'0': all.length})),
      PanelGrid(2, [
        PanelButton.icon(Icons.content_copy, tr('Kopieren'), ed.duplicate),
        PanelButton.icon(Icons.flip, tr('Spiegeln'), stamps.isEmpty ? null : ed.flipSelected),
        PanelButton.icon(Icons.flip_to_front, tr('Vor'), () => ed.restack(front: true)),
        PanelButton.icon(Icons.flip_to_back, tr('Zurück'), () => ed.restack(front: false)),
      ]),
      if (s != null) ...[
        _slider(tr('Größe'), s.size * 1000, 8, 300, (v) {
          final k = v / 1000 / s.size;
          ed.changeSelected((x) => x is! MapStamp ? null : x.snap ? ed.snapped(x.clone()..size = (x.size * k).clamp(MapStamp.minSize, MapStamp.maxSize)) : ed.scaled(x, ed.posOf(x), k), merge: 'größe');
        }),
        _slider(
          tr('Drehung'),
          (s.degrees + 180) % 360 - 180,
          -180,
          180,
          (v) => ed.changeSelected((x) => x is MapStamp ? (x.clone()..degrees = v.abs() < 3 ? 0 : v.roundToDouble()) : null, merge: 'drehen'),
          show: '${((s.degrees + 180) % 360 - 180).round()}°',
        ),
        if (stamps.any((x) => x.ownImage == null)) ...[
          PanelNote(tr('Farbe')),
          PanelColors(
            colors: mapInks,
            value: s.tint ?? mapInks.first,
            onPick: (c) => ed.changeSelected((x) => x is MapStamp ? (x.clone()..tint = c == style || c == mapInks.first ? null : c) : null),
          ),
        ],
        PanelSwitch(
          tr('An Kacheln ausrichten'),
          stamps.every((x) => x.snap),
          (v) => ed.changeSelected((x) => x is MapStamp ? (v ? ed.snapped(x) : (x.clone()..snap = false)) : null),
        ),
      ],
      _delete(),
    ];
  }

  List<Widget> _land() => [
    PanelTitle(tr('Land malen')),
    _seg([(true, tr('Land')), (false, tr('Wasser'))], _set.land, (v) => _pick(() => _set.land = v)),
    _brush(_set.landBrush, (v) => _set.landBrush = v),
    _slider(
      tr('Küste zackig'),
      _map.rough,
      0,
      1,
      (v) => ed.edit(() => _map.rough = (v * 20).round() / 20, merge: 'rough'),
      show: _map.rough < .2 ? tr('glatt') : _map.rough < .7 ? tr('mittel') : tr('stark'),
    ),
    PanelSwitch(tr('Uferlinien'), _map.shoreLines, (v) => ed.edit(() => _map.shoreLines = v)),
  ];

  List<Widget> _terrain(BuildContext context) {
    final p = Palette.of(context);
    Widget swatch(Terrain t) => PanelButton(
      on: _set.terrain == t,
      height: 42,
      onTap: () => _pick(() => _set.terrain = t),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: Color.alphaBlend(_look.terrain[t]!.$1.withValues(alpha: .85), _look.land),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: p.muted.withValues(alpha: .5)),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(terrainName(t))),
        ],
      ),
    );
    return [
      PanelTitle(tr('Gelände malen')),
      PanelGrid(2, [for (final t in Terrain.values) swatch(t)]),
      PanelButton(
        on: _set.terrain == null,
        onTap: () => _pick(() => _set.terrain = null),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [const Icon(Icons.auto_fix_normal), const SizedBox(width: 6), Text(tr('Radierer'))],
        ),
      ),
      _brush(_set.terrainBrush, (v) => _set.terrainBrush = v),
      _slider(
        tr('Weicher Rand'),
        _set.terrainSoft,
        0,
        1,
        (v) => _pick(() => _set.terrainSoft = v),
        show: _set.terrainSoft < .1 ? tr('aus') : _set.terrainSoft < .65 ? tr('mittel') : tr('stark'),
      ),
      PanelSwitch(_set.terrain == null ? tr('Passende Stempel entfernen') : tr('Passende Stempel streuen'), _set.terrainStamps, (v) => _pick(() => _set.terrainStamps = v)),
    ];
  }

  List<Widget> _line(MapLine? x) {
    void set(void Function(MapLine l) f, {String? merge}) {
      if (x != null) ed.edit(() => ed.put(x.clone()..let(f)), merge: merge == null ? null : '$merge:${x.id}');
    }

    final kind = x?.kind ?? _set.line, width = x?.width ?? _set.lineWidth;
    return [
      PanelTitle(x == null ? tr('Linie ziehen') : lineKindName(x.kind)),
      _seg([for (final k in LineKind.values) (k, lineKindName(k))], kind, (k) {
        _set.line = k;
        x == null ? ed.notify() : set((l) => l.kind = k);
      }),
      _slider(tr('Breite'), width, 1, 20, (v) {
        _set.lineWidth = v.roundToDouble();
        x == null ? ed.notify() : set((l) => l.width = v.roundToDouble(), merge: 'breite');
      }),
      if (kind == LineKind.river) ...[
        PanelSwitch(tr('Zur Mündung breiter'), x?.widen ?? _set.lineWiden, (v) {
          _set.lineWiden = v;
          x == null ? ed.notify() : set((l) => l.widen = v);
        }),
      ],
      PanelSwitch(tr('Geschwungen'), x?.curved ?? _set.lineCurved, (v) {
        _set.lineCurved = v;
        x == null ? ed.notify() : set((l) => l.curved = v);
      }),
      if (x != null) ...[
        if (x.kind == LineKind.river && x.widen) PanelButton.icon(Icons.swap_horiz, tr('Mündung ans andere Ende'), () => set((l) => l.points = l.points.reversed.toList())),
        _delete(),
      ],
    ];
  }

  Widget _scatterTile(ScatterSet s) {
    final on = !_set.scatterErase && _set.scatter == s;
    void pick() => _pick(() {
      _set
        ..scatter = s
        ..scatterErase = false;
    });
    if (s == ScatterSet.own && _set.stamp.startsWith(MapStamp.ownPrefix)) return _ownTile(_set.stamp, on, pick);
    return StampTile(ids: ed.stampsOf(s), name: scatterName(s), on: on, look: _look, onTap: pick);
  }

  /// Eigenes Bild als Knopf.
  Widget _ownTile(String asset, bool on, VoidCallback pick) => PanelButton(
    on: on,
    height: 52,
    tip: tr('Eigenes Bild'),
    padding: const EdgeInsets.all(4),
    onTap: pick,
    child: ListenableBuilder(
      listenable: ed.canvas,
      builder: (_, _) => RawImage(image: ed.images.file(ed.stampFile(asset.substring(MapStamp.ownPrefix.length))), fit: BoxFit.contain),
    ),
  );

  List<Widget> _scatter() => [
    PanelTitle(tr('Streuen')),
    PanelGrid(4, gap: 6, [
      for (final s in ScatterSet.values) _scatterTile(s),
    ]),
    PanelButton(
      on: _set.scatterErase,
      onTap: () => _pick(() => _set.scatterErase = !_set.scatterErase),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [const Icon(Icons.auto_fix_normal), const SizedBox(width: 6), Flexible(child: Text(tr('Stempel entfernen')))],
      ),
    ),
    _brush(_set.scatterBrush, (v) => _set.scatterBrush = v),
    if (!_set.scatterErase) ...[
      _slider(
        tr('Dichte'),
        _set.density,
        0,
        1,
        (v) => _pick(() => _set.density = v),
        show: _set.density < .33 ? tr('licht') : _set.density < .6 ? tr('mittel') : tr('hoch'),
      ),
      _slider(tr('Größe mischen'), _set.mix, 0, .5, (v) => _pick(() => _set.mix = v), show: '± ${(_set.mix * 100).round()} %'),
      PanelSwitch(tr('Wege frei halten'), _set.keepPaths, (v) => _pick(() => _set.keepPaths = v)),
    ],
  ];

  static String _groupName(String g) => switch (g) {
    'bauten' => tr('Gebäude'),
    'natur' => tr('Natur'),
    _ => tr('Wege & Zeichen'),
  };

  List<Widget> _stamp(BuildContext context) {
    final p = Palette.of(context), q = _set.stampQuery.toLowerCase();
    bool hit(MapStampAsset s) => q.isEmpty || '${s.de} ${s.en}'.toLowerCase().contains(q);
    final own = {for (final s in _map.stamps) if (s.ownImage != null) s.asset, if (_set.stamp.startsWith(MapStamp.ownPrefix)) _set.stamp};
    Widget wrap(List<Widget> tiles) => Wrap(spacing: 6, runSpacing: 6, children: tiles);
    return [
      PanelTitle(tr('Stempel')),
      _Field(key: const ValueKey('stempel-filter'), value: _set.stampQuery, hint: tr('Filtern …'), icon: Icons.search, onChanged: (v) => _pick(() => _set.stampQuery = v.trim())),
      _slider(tr('Größe'), _set.stampSize * 1000, 8, 300, (v) => _pick(() => _set.stampSize = v / 1000)),
      PanelButton.icon(Icons.add_photo_alternate_outlined, tr('Eigenes Bild als Stempel'), host.addOwnStamp),
      PanelSwitch(tr('An Kacheln ausrichten'), ed.snapNew, ed.setSnapNew),
      if (ed.snapNew)
        _slider(tr('Kacheln pro Kartenbreite'), _map.gridCols.toDouble(), 5, 100, (v) => ed.edit(() => _map.gridCols = v.round(), merge: 'kacheln')),
      if (own.isNotEmpty) ...[
        PanelNote(tr('Eigene Bilder')),
        wrap([
          for (final a in own)
            SizedBox(width: 52, child: _ownTile(a, _set.stamp == a, () => _pick(() => _set.stamp = a))),
        ]),
      ],
      for (final g in stampGroups)
        if (mapStamps.where((s) => s.group == g && hit(s)).toList() case final list when list.isNotEmpty) ...[
          Text(_groupName(g), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
          wrap([
            for (final s in list)
              StampTile(ids: [s.id], name: s.name, on: _set.stamp == s.id, look: _look, plain: _map.chosenStyle == null, onTap: () => _pick(() => _set.stamp = s.id)),
          ]),
        ],
      if (!mapStamps.any(hit)) PanelNote(tr('Kein Stempel gefunden.')),
    ];
  }

  /// Name des Reichs als Schrift in seine Mitte.
  void _writeName(MapRealm r, String name) {
    final (size, spacing, bend) = MapEditor.textDefaults(TextKind.realm);
    final at = boundsOf(r.points).center;
    final t = MapText(id: ed.store.newId(), text: name, x: at.dx, y: at.dy, kind: TextKind.realm, size: size, spacing: spacing, bend: bend);
    ed.edit(() => ed.put(t));
    ed.tool = MapTool.text;
    ed.select([t.id]);
  }

  List<Widget> _realm(BuildContext context, MapRealm? x) {
    final p = Palette.of(context);
    void set(void Function(MapRealm r) f, {String? merge}) {
      if (x != null) ed.edit(() => ed.put(x.clone()..let(f)), merge: merge == null ? null : '$merge:${x.id}');
    }

    final found = x?.entryId == null ? null : ed.store.entry(x!.entryId!);
    final e = found == null || found.deleted ? null : found;
    return [
      PanelTitle(x == null ? tr('Reich') : (e?.title ?? (x.name.isEmpty ? tr('Reich') : x.name))),
      if (x != null) ...[
        if (e != null)
          PanelButton(
            height: 52,
            onTap: () => host.openRealm(x),
            child: Row(
              children: [
                EntryAvatar(entry: e, size: 30),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.title.isEmpty ? tr('Ohne Titel') : e.title),
                      Text(ed.store.typeOf(e)?.name ?? '', style: TextStyle(fontSize: 12, color: p.muted)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr('Verknüpfung lösen'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => set((r) => r.entryId = null),
                  icon: const Icon(Icons.link_off, size: 18),
                ),
              ],
            ),
          )
        else ...[
          _Field(key: ValueKey('reich-${x.id}'), value: x.name, hint: tr('Name'), onChanged: (v) => set((r) => r.name = v.trim(), merge: 'name')),
          PanelButton.icon(Icons.link, tr('Idee verknüpfen …'), () => host.linkRealm(x)),
        ],
        if ((e?.title ?? x.name).trim() case final name when name.isNotEmpty)
          PanelButton.icon(Icons.title, tr('Namen auf die Karte schreiben'), () => _writeName(x, name)),
        PanelNote(tr('Farbe')),
        PanelColors(colors: realmColors, value: x.color, onPick: (c) => set((r) => r.color = c)),
      ],
      _slider(
        tr('Deckkraft'),
        x?.alpha ?? _set.realmAlpha,
        .05,
        1,
        (v) {
          _set.realmAlpha = v;
          x == null ? ed.notify() : set((r) => r.alpha = v, merge: 'deckkraft');
        },
        show: '${((x?.alpha ?? _set.realmAlpha) * 100).round()} %',
      ),
      PanelSwitch(tr('An der Küste enden'), x?.coast ?? _set.realmCoast, (v) {
        _set.realmCoast = v;
        x == null ? ed.notify() : set((r) => r.coast = v);
      }),
      if (x != null) _delete(),
    ];
  }

  static String textKindName(TextKind k) => switch (k) {
    TextKind.sea => tr('Meer'),
    TextKind.mountain => tr('Gebirge'),
    TextKind.realm => tr('Reich'),
    TextKind.place => tr('Ort'),
  };

  List<Widget> _text(MapText? x) {
    void set(void Function(MapText t) f, {String? merge}) {
      if (x != null) ed.edit(() => ed.put(x.clone()..let(f)), merge: merge == null ? null : '$merge:${x.id}');
    }

    return [
      PanelTitle(tr('Schrift')),
      if (x != null) _Field(key: ValueKey('text-${x.id}'), value: x.text, hint: tr('Text'), focus: host.textFocus, onChanged: (v) => set((t) => t.text = v, merge: 'text')),
      _seg([for (final k in TextKind.values) (k, textKindName(k))], x?.kind ?? _set.text, (k) {
        _set.text = k;
        final (size, spacing, bend) = MapEditor.textDefaults(k);
        x == null
            ? ed.notify()
            : set(
                (t) => t
                  ..kind = k
                  ..size = size
                  ..spacing = spacing
                  ..bend = bend,
              );
      }),
      if (x == null)
        PanelNote(tr('Auf die Karte tippen, um einen Namen zu schreiben.'))
      else ...[
        _slider(tr('Bogen'), x.bend, -180, 180, (v) => set((t) => t.bend = v.abs() < 4 ? 0 : v.roundToDouble(), merge: 'bogen'), show: '${x.bend.round()}°'),
        _slider(tr('Größe'), x.size, 12, 160, (v) => set((t) => t.size = v.roundToDouble(), merge: 'größe')),
        _slider(tr('Abstand'), x.spacing, -4, 80, (v) => set((t) => t.spacing = v.roundToDouble(), merge: 'abstand')),
        PanelNote(tr('Farbe')),
        PanelColors(colors: mapInks, value: x.color ?? mapInks.first, onPick: (c) => set((t) => t.color = c == mapInks.first ? null : c)),
        _delete(),
      ],
    ];
  }

  List<Widget> _pin(BuildContext context, MapPin? x) {
    if (x == null) {
      final next = ed.pinTarget;
      return [
        PanelTitle(tr('Pin setzen')),
        if (next != null) ...[
          PanelNote(tr('Jetzt auf die Karte tippen: {0}', {'0': pinTargetName(next)})),
          PanelButton.icon(Icons.close, tr('Abbrechen'), () => _pick(() => ed.pinTarget = null)),
        ],
        PanelButton.icon(Icons.add_location_alt_outlined, tr('Neuen Ort erstellen'), () => host.choosePin(PinChoice.place), primary: next == null),
        PanelButton.icon(Icons.search, tr('Bestehende Idee wählen'), () => host.choosePin(PinChoice.idea)),
        PanelButton.icon(Icons.map_outlined, tr('Detailkarte verknüpfen'), () => host.choosePin(PinChoice.map)),
        PanelSwitch(tr('Namen anzeigen'), _set.pinNames, (v) => _pick(() => _set.pinNames = v)),
      ];
    }
    final info = PinInfo.of(ed.store, x, Palette.of(context).accent);
    return [
      PanelTitle(info.label.isEmpty ? tr('Pin') : info.label),
      PanelButton.icon(Icons.open_in_new, tr('Öffnen'), () => host.openPin(x)),
      PanelButton.icon(Icons.emoji_symbols_outlined, tr('Symbol wählen …'), () => host.pinSymbol(x)),
      PanelButton.icon(Icons.map_outlined, tr('Detailkarte verknüpfen …'), () => host.pinDetail(x)),
      PanelSwitch(tr('Namen anzeigen'), x.showName, (v) => ed.edit(() => ed.put(x.clone()..showName = v))),
      _delete(),
    ];
  }

  static String pinTargetName(Object o) => switch (o) {
    Entry e => e.title.isEmpty ? tr('Ohne Titel') : e.title,
    WorldMap m => m.name,
    _ => '$o',
  };
}

/// Vorgabe für Maßstab und Legende je Kartenart.
MapLegend defaultLegend(MapKind k) => switch (k) {
  MapKind.region => MapLegend(width: 120, unit: tr('Meilen')),
  _ => MapLegend(width: 600, unit: tr('Meilen')),
};

extension<T> on T {
  void let(void Function(T x) f) => f(this);
}

/// Textfeld, das Änderungen von außen (Rückgängig, Abgleich) übernimmt, ohne beim Tippen zu springen.
class _Field extends StatefulWidget {
  const _Field({super.key, required this.value, required this.hint, required this.onChanged, this.icon, this.focus, this.number = false});
  final String value, hint;
  final ValueChanged<String> onChanged;
  final IconData? icon;
  final FocusNode? focus;
  final bool number;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final TextEditingController _c = TextEditingController(text: widget.value);
  FocusNode? _mine;
  FocusNode get _focus => widget.focus ?? (_mine ??= FocusNode());

  @override
  void didUpdateWidget(_Field old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    final same = _focus.hasFocus && (_c.text.trim() == widget.value || widget.number);
    if (!same && _c.text != widget.value) _c.text = widget.value;
  }

  @override
  void dispose() {
    _c.dispose();
    _mine?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 40,
    child: TextField(
      controller: _c,
      focusNode: _focus,
      style: const TextStyle(fontSize: 14),
      keyboardType: widget.number ? const TextInputType.numberWithOptions(decimal: true) : null,
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        prefixIcon: widget.icon == null ? null : Icon(widget.icon, size: 18),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      onChanged: widget.onChanged,
      // Danach gelten wieder die Tasten der Karte.
      onTapOutside: (_) => _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild),
      onSubmitted: (_) => _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild),
    ),
  );
}

// ---- Ebenen ----

class MapLayerList extends StatelessWidget {
  const MapLayerList({super.key, required this.ed, this.title = true});
  final MapEditor ed;
  final bool title;

  static MapTool? toolOf(MapLayer l) => switch (l) {
    MapLayer.texts => MapTool.text,
    MapLayer.pins => MapTool.pin,
    MapLayer.stamps => MapTool.stamp,
    MapLayer.lines => MapTool.line,
    MapLayer.realms => MapTool.realm,
    MapLayer.legend => null,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ed,
    builder: (context, _) {
      final p = Palette.of(context), layers = ed.map.layers, order = layers.order;
      Widget small(IconData i, String tip, bool strong, VoidCallback onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        icon: Icon(i, size: 19, color: strong ? p.accentText : p.muted.withValues(alpha: .75)),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title) Padding(padding: const EdgeInsets.only(bottom: 6), child: PanelTitle(tr('Ebenen'))),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: order.length,
            onReorderItem: (from, to) => ed.edit(() {
              final next = [...order], l = next.removeAt(from);
              next.insert(to.clamp(0, next.length), l);
              ed.map.layers = layers.reordered(next);
            }),
            itemBuilder: (context, i) {
              final l = order[i];
              final (icon, name) = layerFace(l);
              final on = l == MapLayer.legend && ed.map.legend == null ? false : layers.visible(l), locked = layers.locked.contains(l);
              return Material(
                key: ValueKey(l),
                color: Colors.transparent,
                child: Container(
                  height: 35,
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: p.line))),
                  child: Row(
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: SizedBox(width: 24, height: 34, child: Icon(Icons.drag_indicator, size: 17, color: p.muted.withValues(alpha: .7))),
                        ),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            ed.sel.clear();
                            ed.tool = toolOf(l) ?? MapTool.select;
                            ed.notify();
                          },
                          child: Row(
                            children: [
                              Icon(icon, size: 18, color: p.muted),
                              const SizedBox(width: 8),
                              Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: on ? p.ink : p.muted))),
                            ],
                          ),
                        ),
                      ),
                      small(locked ? Icons.lock : Icons.lock_open, locked ? tr('Ebene entsperren') : tr('Ebene sperren'), locked, () => ed.edit(() {
                        ed.map.layers = layers.toggleLocked(l);
                        ed.sel.clear();
                      })),
                      small(on ? Icons.visibility_outlined : Icons.visibility_off_outlined, on ? tr('Ausblenden') : tr('Einblenden'), on, () => ed.edit(() {
                        if (l == MapLayer.legend && ed.map.legend == null) {
                          ed.map.legend = defaultLegend(ed.map.kind);
                          if (!layers.visible(l)) ed.map.layers = layers.toggleHidden(l);
                        } else {
                          ed.map.layers = layers.toggleHidden(l);
                        }
                        ed.sel.clear();
                      })),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      );
    },
  );
}
