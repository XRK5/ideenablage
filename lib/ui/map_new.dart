import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../map_assets.dart';
import '../worldbuilding.dart';
import 'map_panels.dart';
import 'theme.dart';

/// Woher der Untergrund einer Karte „Leer oder eigenes Bild“ kommt.
enum MapSource { drawn, file, parchment, sample }

/// Auswahl aus dem Fenster „Neue Karte“.
class NewMap {
  const NewMap(this.name, this.kind, this.style, {this.source = MapSource.drawn, this.parchment});
  final String name;
  final MapKind kind;
  final MapStyle style;
  final MapSource source;
  final Parchment? parchment;

  void setup(WorldMap m) {
    m
      ..kind = kind
      ..seed = 1 + math.Random().nextInt(1 << 30)
      // Fertiges Pergament und Beispielkarte sehen aus wie vor den Kartenstilen.
      ..chosenStyle = parchment == null ? style : null;
    if (kind == MapKind.free) return;
    m
      ..legend = defaultLegend(kind)
      ..land = LandMask.filled(m.aspect, land: kind != MapKind.world);
  }
}

/// Kartenarten, für die es Werkzeuge gibt.
const mapKinds = [MapKind.world, MapKind.region, MapKind.free];

(String, String) kindName(MapKind k) => switch (k) {
  MapKind.world => (tr('Welt'), tr('Kontinente, Meere, Reiche')),
  MapKind.region => (tr('Region'), tr('Ein Landstrich mit Orten')),
  MapKind.city => (tr('Stadt'), tr('Straßen, Häuser, Mauer')),
  MapKind.building => (tr('Gebäude'), tr('Räume und Stockwerke')),
  MapKind.dungeon => (tr('Dungeon'), tr('Gänge, Kammern, Höhlen')),
  MapKind.free => (tr('Leer oder eigenes Bild'), tr('Alle Werkzeuge')),
};

/// Vorschaubild eines Stils, fertig in der App dabei.
class StyleThumb extends StatelessWidget {
  const StyleThumb(this.style, {super.key, this.width, required this.height});
  final MapStyle style;
  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: Image.asset('assets/map_art/style_${style.name}.jpg', width: width ?? double.infinity, height: height, fit: BoxFit.cover),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.on, required this.onTap, required this.child, this.padding = 7});
  final bool on;
  final VoidCallback onTap;
  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? p.hover : p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: on ? p.accent : p.line, width: on ? 1.5 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: EdgeInsets.all(padding), child: child)),
      ),
    );
  }
}

class StyleCards extends StatelessWidget {
  const StyleCards({super.key, required this.value, required this.onPick, this.columns = 4});
  final MapStyle? value;
  final ValueChanged<MapStyle> onPick;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return PanelGrid(columns, gap: 9, [
      for (final s in MapStyle.values)
        _Card(
          on: s == value,
          padding: 5,
          onTap: () => onPick(s),
          child: Column(
            children: [
              StyleThumb(s, height: 50),
              const SizedBox(height: 4),
              Text(styleName(s), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: s == value ? p.accentText : p.ink)),
            ],
          ),
        ),
    ]);
  }
}

/// Stil am Handy wählen.
Future<MapStyle?> showStyleDialog(BuildContext context, MapStyle? now) => showDialog<MapStyle>(
  context: context,
  builder: (c) => AlertDialog(
    title: Text(tr('Stil')),
    content: SizedBox(width: 320, child: StyleCards(value: now, columns: 2, onPick: (s) => Navigator.pop(c, s))),
  ),
);

/// „Stil Pergament ▾“ in der Kopfzeile.
class StyleButton extends StatelessWidget {
  const StyleButton({super.key, required this.style, required this.onPick});
  final MapStyle? style;
  final ValueChanged<MapStyle> onPick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return PopupMenuButton<MapStyle>(
      tooltip: tr('Stil der Karte'),
      initialValue: style,
      onSelected: onPick,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final s in MapStyle.values)
          PopupMenuItem(
            value: s,
            height: 58,
            child: Row(
              children: [
                StyleThumb(s, width: 96, height: 42),
                const SizedBox(width: 12),
                Expanded(child: Text(styleName(s))),
                if (s == style) Icon(Icons.check, size: 18, color: p.accentText),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Stil'), style: TextStyle(fontSize: 13, color: p.muted)),
            const SizedBox(width: 7),
            Text(style == null ? tr('Wählen') : styleName(style!), style: TextStyle(fontSize: 14, color: p.ink)),
            Icon(Icons.arrow_drop_down, color: p.ink),
          ],
        ),
      ),
    );
  }
}

Future<NewMap?> showNewMapDialog(BuildContext context) => showDialog<NewMap>(context: context, builder: (_) => const _NewMapDialog());

class _NewMapDialog extends StatefulWidget {
  const _NewMapDialog();
  @override
  State<_NewMapDialog> createState() => _NewMapDialogState();
}

class _NewMapDialogState extends State<_NewMapDialog> {
  final _name = TextEditingController();
  MapKind _kind = MapKind.world;
  MapStyle _style = MapStyle.parchment;
  (MapSource, Parchment?) _from = (MapSource.drawn, null);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final (source, parchment) = _kind == MapKind.free ? _from : (MapSource.drawn, null);
    Navigator.pop(context, NewMap(_name.text.trim(), _kind, _style, source: source, parchment: parchment));
  }

  Widget _kindCard(Palette p, MapKind k) {
    final (name, note) = kindName(k);
    final on = k == _kind;
    return _Card(
      on: on,
      onTap: () => setState(() => _kind = k),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: k == MapKind.free
                ? Container(height: 93, color: p.ground, alignment: Alignment.center, child: Icon(Icons.add_photo_alternate_outlined, size: 30, color: p.muted))
                : Image.asset('assets/map_art/kind_${k.name}.jpg', height: 93, width: double.infinity, fit: BoxFit.cover),
          ),
          const SizedBox(height: 6),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? p.accentText : p.ink)),
          Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
        ],
      ),
    );
  }

  Widget _source(MapSource s, Parchment? pa, String name) =>
      PanelButton(on: _from == (s, pa), onTap: () => setState(() => _from = (s, pa)), child: Text(name));

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context), narrow = MediaQuery.sizeOf(context).width < 640;
    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 9),
      child: Text(t, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink)),
    );
    final free = _kind == MapKind.free;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 40, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: EdgeInsets.all(narrow ? 16 : 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Neue Karte'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: p.ink)),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _name,
                        autofocus: !narrow,
                        decoration: InputDecoration(hintText: tr('Name der Karte')),
                        onSubmitted: (_) => _create(),
                      ),
                      const SizedBox(height: 14),
                      PanelGrid(narrow ? 2 : 3, gap: 10, [for (final k in mapKinds) _kindCard(p, k)]),
                      if (free) ...[
                        label(tr('Untergrund')),
                        PanelGrid(narrow ? 2 : 3, [
                          _source(MapSource.drawn, null, tr('Leer')),
                          _source(MapSource.file, null, tr('Eigenes Bild wählen …')),
                          for (final x in parchments.skip(1)) _source(MapSource.parchment, x, x.name),
                          _source(MapSource.sample, parchments.first, tr('Beispielkarte')),
                        ]),
                      ],
                      if (!free || _from.$2 == null) ...[
                        label(tr('Stil')),
                        StyleCards(value: _style, columns: narrow ? 2 : 4, onPick: (s) => setState(() => _style = s)),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 10,
                children: [
                  Text(tr('Der Stil lässt sich später jederzeit wechseln.'), style: TextStyle(fontSize: 13, color: p.muted)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
                      FilledButton(onPressed: _create, child: Text(tr('Karte anlegen'))),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
