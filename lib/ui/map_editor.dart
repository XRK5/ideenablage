import 'dart:async';
import 'dart:io' show File, Directory;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Offset, Rect, Size;
import 'package:path/path.dart' as p;

import '../map_assets.dart';
import '../map_geometry.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'map_art.dart';
import 'map_look.dart';
import 'map_pins.dart';
import 'map_scene.dart';

enum MapTool { select, land, terrain, line, scatter, stamp, realm, text, pin }

/// Stempel, die der Streupinsel zusammen verteilt, mit ihrer üblichen Größe (Anteil der Kartenbreite).
enum ScatterSet {
  pines(['treePine', 'treePines', 'treePineTall', 'treePineLarge', 'treePines'], .034),
  trees(['treeTall', 'bush', 'treeTall'], .028),
  mountains(['rocksMountain', 'rocksMountain', 'rocksTall', 'rocksMountain'], .062),
  rocks(['rocks', 'rocksA', 'rocksB'], .026),
  palms(['palm', 'palmLarge'], .032),
  cacti(['cactus', 'cactusLarge', 'rocksB'], .02),
  houses(['house', 'houseSmall', 'houseChimney', 'houseTall'], .03),
  waves(['waves'], .03),

  /// Der Stempel, der im Werkzeug „Stempel“ gewählt ist.
  own([], .05);

  const ScatterSet(this.stamps, this.size);
  final List<String> stamps;
  final double size;

  /// Gehört ins Wasser statt aufs Land.
  bool get atSea => this == waves;

  static ScatterSet? forTerrain(Terrain t) => switch (t) {
    Terrain.forest => pines,
    Terrain.grass => trees,
    Terrain.desert => cacti,
    Terrain.snow => null,
    Terrain.swamp => trees,
    Terrain.rock => mountains,
  };
}

/// Einstellungen der Werkzeuge. Bleiben beim Kartenwechsel erhalten, solange die App läuft.
class MapSettings {
  static final MapSettings now = MapSettings();
  bool land = true;
  double landBrush = 60;

  /// null = Radierer.
  Terrain? terrain = Terrain.forest;
  double terrainBrush = 70, terrainSoft = .4;
  bool terrainStamps = true;
  LineKind line = LineKind.river;
  double lineWidth = 4;
  bool lineWiden = true, lineCurved = true;
  ScatterSet scatter = ScatterSet.pines;
  bool scatterErase = false;
  double scatterBrush = 80, density = .65, mix = .2;
  bool keepPaths = true;
  String stamp = 'castle';
  double stampSize = .05;
  double realmAlpha = .3;
  bool realmCoast = true;
  TextKind text = TextKind.place;
  bool pinNames = true;
  String stampQuery = '';

  /// Kopierte Teile und die Karte, von der sie stammen.
  List<MapItem> clip = const [];
  String? clipMap;
}

/// Alles, was an einer offenen Karte geändert wird: Auswahl, Rückgängig, Befehle. Teile der Karte sind
/// unveränderlich; geändert wird immer eine Kopie, die das alte Teil ersetzt.
class MapEditor extends ChangeNotifier {
  MapEditor(this.store, this.map) {
    _rev = map.revision;
    scene = MapScene(map);
    images = MapImages(tick);
    scene.tick.addListener(tick);
  }
  final AppStore store;
  WorldMap map;
  late final MapScene scene;
  late final MapImages images;
  final MapSettings set = MapSettings.now;

  /// Zählt hoch, wenn nur neu gezeichnet werden muss (Pinselstrich, Ziehen).
  final ValueNotifier<int> canvas = ValueNotifier(0);
  bool _gone = false;
  void tick() {
    if (!_gone) canvas.value++;
  }

  void notify() {
    if (_gone) return;
    notifyListeners();
    tick();
  }

  @override
  void dispose() {
    _gone = true;
    scene.tick.removeListener(tick);
    scene.dispose();
    images.dispose();
    canvas.dispose();
    super.dispose();
  }

  // ---- Karte und Zeichnung ----

  /// Größe in Karten-Einheiten; leer, solange das Hintergrundbild lädt.
  Size size = Size.zero;
  GridRect? landDirty, terrainDirty;

  /// Mitten im Pinselstrich: Feinheiten der Zeichnung warten bis zum Loslassen.
  bool painting = false;

  void prepareScene() {
    scene.sync(map, size, landDirty: landDirty, terrainDirty: terrainDirty, quick: painting);
    landDirty = terrainDirty = null;
  }

  /// Neuer Stand aus der Datenhaltung (Abgleich, Verwerfen).
  void follow(WorldMap m) {
    if (identical(m, map) && m.revision == _rev) return;
    map = m;
    _rev = m.revision;
    _undo.clear();
    _redo.clear();
    _merge = null;
    sel.removeWhere((id) => item(id) == null);
    if (map.image == null) size = map.drawnSize;
  }

  // ---- Werkzeug ----

  MapTool _tool = MapTool.select;
  MapTool get tool => _tool;
  set tool(MapTool t) {
    if (t == _tool) return;
    _tool = t;
    points.clear();
    dropEmptyTexts();
    final keep = switch (t) {
      MapTool.select => true,
      MapTool.line => one is MapLine,
      MapTool.realm => one is MapRealm,
      MapTool.text => one is MapText,
      MapTool.pin => one is MapPin,
      _ => false,
    };
    if (!keep) sel.clear();
    notify();
  }

  /// Punkte der Linie oder des Reichs, das gerade gezeichnet wird.
  final List<Offset> points = [];

  /// Neu gesetzte Schrift, deren Textfeld den Tastaturfokus bekommen soll.
  String? focusText;

  /// Vorab gewähltes Ziel für den nächsten Pin.
  Object? pinTarget;

  // ---- Rückgängig ----

  final List<MapContent> _undo = [], _redo = [];
  late int _rev;
  String? _merge;
  bool? saveMode;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get dirty => store.isMapDirty(map.id);

  /// Stand vor der nächsten Änderung merken. Gleiches [merge] hintereinander ist ein einziger Schritt.
  void remember({String? merge, MapContent? before}) {
    if (merge != null && merge == _merge) return;
    _merge = merge;
    _undo.add(before ?? MapContent.of(map));
    if (_undo.length > 200) _undo.removeAt(0);
    _redo.clear();
    store.touchMap(map);
    saveMode ??= true;
  }

  void edit(VoidCallback change, {String? merge}) {
    remember(merge: merge);
    change();
    notify();
  }

  void endMerge() => _merge = null;

  void _jump(List<MapContent> from, List<MapContent> to) {
    if (from.isEmpty) return;
    to.add(MapContent.of(map));
    from.removeLast().applyTo(map);
    if (map.image == null) size = map.drawnSize;
    _merge = null;
    points.clear();
    sel.removeWhere((id) => item(id) == null);
    store.touchMap(map);
    notify();
  }

  void undo() {
    if (points.isNotEmpty) {
      points.removeLast();
      notify();
      return;
    }
    _jump(_undo, _redo);
  }

  void redo() => _jump(_redo, _undo);

  /// Letzten Schritt spurlos zurücknehmen (abgebrochener Pinselstrich, zweiter Finger).
  void revert() {
    if (_undo.isEmpty) return;
    _undo.removeLast().applyTo(map);
    _merge = null;
    sel.removeWhere((id) => item(id) == null);
    notify();
  }

  void setSaveMode(bool on) {
    store.holdMap(map.id, !on);
    saveMode = on;
    notify();
  }

  Future<void> saveNow() async {
    if (!dirty) return;
    setSaveMode(true);
    dropEmptyTexts();
    await store.saveMap(map);
    store.sync.flush();
    notify();
  }

  // ---- Teile ----

  final Set<String> sel = {};
  MapPin? pin(String id) => map.pins.where((x) => x.id == id).firstOrNull;

  MapItem? item(String id) {
    for (final l in <List<MapItem>>[map.stamps, map.texts, map.lines, map.realms, map.pins]) {
      for (final x in l) {
        if (x.id == id) return x;
      }
    }
    return null;
  }

  List<MapItem> get selected => sel.isEmpty
      ? const []
      : [
          for (final l in <List<MapItem>>[map.realms, map.lines, map.stamps, map.texts, map.pins])
            for (final x in l)
              if (sel.contains(x.id)) x,
        ];

  /// Das einzige markierte Teil.
  MapItem? get one => sel.length == 1 ? item(sel.first) : null;

  static MapLayer layerOf(MapItem x) => switch (x) {
    MapStamp() => MapLayer.stamps,
    MapText() => MapLayer.texts,
    MapLine() => MapLayer.lines,
    MapRealm() => MapLayer.realms,
    _ => MapLayer.pins,
  };

  bool editable(MapLayer l) => map.layers.editable(l);

  void select(Iterable<String> ids) {
    sel
      ..clear()
      ..addAll(ids);
    notify();
  }

  void toggle(String id) {
    if (!sel.remove(id)) sel.add(id);
    notify();
  }

  void selectAll() => select([
    for (final x in <MapItem>[...map.stamps, ...map.texts, ...map.lines, ...map.realms, ...map.pins])
      if (editable(layerOf(x))) x.id,
  ]);

  /// Teil einsetzen: ersetzt das mit derselben ID, sonst kommt es obenauf dazu.
  void put(MapItem x) {
    void place<T extends MapItem>(List<T> l, T x) {
      final i = l.indexWhere((o) => o.id == x.id);
      i < 0 ? l.add(x) : l[i] = x;
    }

    switch (x) {
      case MapStamp():
        place(map.stamps, x);
      case MapText():
        place(map.texts, x);
      case MapLine():
        place(map.lines, x);
      case MapRealm():
        place(map.realms, x);
      case MapPin():
        place(map.pins, x);
    }
  }

  /// Jedes markierte Teil durch [change] ersetzen (null = bleibt).
  void changeSelected(MapItem? Function(MapItem x) change, {String? merge}) => edit(() {
    for (final x in selected) {
      final y = change(x);
      if (y != null) put(y);
    }
  }, merge: merge == null ? null : '$merge:${sel.join(',')}');

  void removeIds(Set<String> ids) {
    bool gone(MapItem x) => ids.contains(x.id);
    map.stamps.removeWhere(gone);
    map.texts.removeWhere(gone);
    map.lines.removeWhere(gone);
    map.realms.removeWhere(gone);
    map.pins.removeWhere(gone);
    sel.removeAll(ids);
  }

  void deleteSelected() {
    if (sel.isNotEmpty) edit(() => removeIds({...sel}));
  }

  /// Schrift ohne Text ist unsichtbar und bliebe sonst als Rest liegen.
  void dropEmptyTexts() {
    final empty = {for (final t in map.texts) if (t.text.trim().isEmpty) t.id};
    if (empty.isEmpty) return;
    removeIds(empty);
    if (_undo.isNotEmpty) store.touchMap(map);
  }

  // ---- Kopieren ----

  void copy() {
    if (sel.isEmpty) return;
    set
      ..clip = selected
      ..clipMap = map.id;
  }

  /// Einfügen, leicht versetzt oder mit der Mitte bei [at].
  Future<void> paste({Offset? at}) async {
    final clip = set.clip;
    if (clip.isEmpty) return;
    final from = set.clipMap;
    if (from != null && from != map.id) await _copyStampFiles(from, clip);
    if (_gone) return;
    final mid = boundsOf([for (final x in clip) posOf(x)]).center;
    _add(clip, at == null ? const Offset(28, 28) : at - mid);
  }

  void duplicate() => _add(selected, const Offset(28, 28));

  void _add(List<MapItem> items, Offset by) {
    if (items.isEmpty) return;
    edit(() {
      sel.clear();
      for (final x in items) {
        final id = store.newId();
        final MapItem y = switch (x) {
          MapStamp s => s.copyAs(id),
          MapText t => t.copyAs(id),
          MapLine l => l.copyAs(id),
          MapRealm r => r.copyAs(id),
          MapPin o => MapPin(id: id, x: o.x, y: o.y, entryId: o.entryId, mapId: o.mapId == map.id ? null : o.mapId, label: o.label, symbol: o.symbol, showName: o.showName),
          _ => x,
        };
        put(moved(y, by));
        sel.add(id);
      }
    });
  }

  String get dir => p.join(store.root.path, 'maps', map.id);
  String stampFile(String name) => p.join(dir, name);

  Future<void> _copyStampFiles(String from, List<MapItem> items) async {
    for (final f in {for (final x in items) if (x is MapStamp) ?x.ownImage}) {
      final src = File(p.join(store.root.path, 'maps', from, f)), to = File(stampFile(f));
      if (!await src.exists() || await to.exists()) continue;
      await Directory(dir).create(recursive: true);
      await src.copy(to.path);
    }
  }

  // ---- Verschieben, Größe, Drehen ----

  Offset posOf(MapItem x) => switch (x) {
    MapStamp s => Offset(s.x * size.width, s.y * size.height),
    MapPin o => Offset(o.x * size.width, o.y * size.height),
    MapText t => Offset(t.x, t.y),
    MapLine l => boundsOf(l.points).center,
    MapRealm r => boundsOf(r.points).center,
    _ => Offset.zero,
  };

  static double _unit(double v) => v.clamp(0, 1).toDouble();

  MapItem moved(MapItem x, Offset d) => switch (x) {
    MapStamp s => s.clone()
      ..x = _unit(s.x + d.dx / size.width)
      ..y = _unit(s.y + d.dy / size.height),
    MapPin o => o.clone()
      ..x = _unit(o.x + d.dx / size.width)
      ..y = _unit(o.y + d.dy / size.height),
    MapText t => t.clone()
      ..x = t.x + d.dx
      ..y = t.y + d.dy,
    MapLine l => l.clone()..points = [for (final o in l.points) o + d],
    MapRealm r => r.clone()..points = [for (final o in r.points) o + d],
    _ => x,
  };

  /// Größer oder kleiner um den festen Punkt [c].
  MapItem scaled(MapItem x, Offset c, double k) {
    Offset at(Offset o) => c + (o - c) * k;
    switch (x) {
      case MapStamp s:
        final m = at(posOf(s));
        return s.clone()
          ..x = _unit(m.dx / size.width)
          ..y = _unit(m.dy / size.height)
          ..size = (s.size * k).clamp(MapStamp.minSize, MapStamp.maxSize).toDouble();
      case MapText t:
        final m = at(Offset(t.x, t.y));
        return t.clone()
          ..x = m.dx
          ..y = m.dy
          ..size = (t.size * k).clamp(8, 400).toDouble()
          ..spacing = t.spacing * k;
      case MapPin o:
        final m = at(posOf(o));
        return o.clone()
          ..x = _unit(m.dx / size.width)
          ..y = _unit(m.dy / size.height);
      case MapLine l:
        return l.clone()..points = [for (final o in l.points) at(o)];
      case MapRealm r:
        return r.clone()..points = [for (final o in r.points) at(o)];
      default:
        return x;
    }
  }

  /// Um [deg] Grad um [c] drehen.
  MapItem rotated(MapItem x, Offset c, double deg) {
    final a = deg * math.pi / 180, co = math.cos(a), si = math.sin(a);
    Offset at(Offset o) => c + Offset((o.dx - c.dx) * co - (o.dy - c.dy) * si, (o.dx - c.dx) * si + (o.dy - c.dy) * co);
    switch (x) {
      case MapStamp s:
        final m = at(posOf(s));
        return s.clone()
          ..x = _unit(m.dx / size.width)
          ..y = _unit(m.dy / size.height)
          ..degrees = s.degrees + deg;
      case MapText t:
        final m = at(Offset(t.x, t.y));
        return t.clone()
          ..x = m.dx
          ..y = m.dy
          ..angle = (t.angle + deg + 180) % 360 - 180;
      case MapPin o:
        final m = at(posOf(o));
        return o.clone()
          ..x = _unit(m.dx / size.width)
          ..y = _unit(m.dy / size.height);
      case MapLine l:
        return l.clone()..points = [for (final o in l.points) at(o)];
      case MapRealm r:
        return r.clone()..points = [for (final o in r.points) at(o)];
      default:
        return x;
    }
  }

  void nudge(Offset d) => changeSelected((x) => x is MapStamp && x.snap ? snapped(moved(x, d) as MapStamp) : moved(x, d), merge: 'nudge');

  void flipSelected() {
    final box = boundsOf([for (final x in selected) posOf(x)]);
    changeSelected((x) {
      if (x is! MapStamp) return null;
      final s = x.clone()..flip = !x.flip;
      if (x.degrees != 0) s.degrees = -x.degrees;
      if (sel.length > 1) s.x = _unit((box.left + box.right) / size.width - x.x);
      return s;
    });
  }

  /// Ganz nach vorn bzw. ganz nach hinten.
  void restack({required bool front}) => edit(() {
    void sort<T extends MapItem>(List<T> l) {
      final mine = [for (final x in l) if (sel.contains(x.id)) x], rest = [for (final x in l) if (!sel.contains(x.id)) x];
      if (mine.isEmpty) return;
      l
        ..clear()
        ..addAll(front ? [...rest, ...mine] : [...mine, ...rest]);
    }

    sort(map.stamps);
    sort(map.texts);
    sort(map.lines);
    sort(map.realms);
    sort(map.pins);
  });

  // ---- Kacheln ----

  bool get snapNew => store.prefs.getBool('mapSnap') ?? false;
  Future<void> setSnapNew(bool v) async {
    await store.prefs.setBool('mapSnap', v);
    notify();
  }

  /// Größe auf ganze Kacheln runden, linke obere Ecke auf eine Kachelkante.
  MapStamp snapped(MapStamp s) {
    final cell = 1 / map.gridCols, n = (s.size / cell).round().clamp(1, map.gridCols), sz = n * cell;
    final ratio = size.width / size.height, cellY = cell * ratio, halfX = sz / 2, halfY = sz * ratio / 2;
    return s.clone()
      ..snap = true
      ..size = sz
      ..x = _unit(((s.x - halfX) / cell).round() * cell + halfX)
      ..y = _unit(((s.y - halfY) / cellY).round() * cellY + halfY);
  }

  // ---- Treffen ----

  /// Oberstes Teil bei [at] (Karten-Einheiten). [px]: Pixel je Einheit, [slack]: Spielraum in Pixeln.
  MapItem? hit(Offset at, {required double px, double slack = 5, bool realms = true, Set<MapLayer>? only}) {
    for (final l in map.layers.order) {
      if (!editable(l) || (only != null && !only.contains(l))) continue;
      final MapItem? x = switch (l) {
        MapLayer.pins => _hitPin(at, px, slack),
        MapLayer.stamps => _hitStamp(at, px, slack),
        MapLayer.texts => map.texts.reversed.where((t) => scene.textArt(t).hit(at, slack * .5 / px)).firstOrNull,
        MapLayer.lines => _hitLine(at, px, slack),
        MapLayer.realms => realms ? realmAt(at) : null,
        MapLayer.legend => null,
      };
      if (x != null) return x;
    }
    return null;
  }

  MapPin? _hitPin(Offset at, double px, double slack) {
    for (final o in map.pins.reversed) {
      final d = (at - posOf(o)) * px + const Offset(0, PinInfo.size / 2);
      if (d.distance <= PinInfo.size / 2 + slack) return o;
    }
    return null;
  }

  MapStamp? _hitStamp(Offset at, double px, double slack) {
    final lib = StampLibrary.loaded;
    MapStamp? near;
    for (final s in map.stamps.reversed) {
      final side = s.size * mapUnits, d = at - posOf(s), extra = math.max(slack, 11 - side * px / 2) / px;
      if (d.distance > side * .71 + extra) continue;
      final a = -s.degrees * math.pi / 180;
      var x = d.dx * math.cos(a) - d.dy * math.sin(a), y = d.dx * math.sin(a) + d.dy * math.cos(a);
      if (s.flip) x = -x;
      final art = s.ownImage == null && lib != null ? lib[s.asset] : null;
      if (!drawnBox(s).inflate(extra).contains(Offset(x, y))) continue;
      // In einem dichten Wald zählt die Zeichnung, nicht das Rechteck darum.
      final fill = art?.fill;
      if (fill == null || side * px < 26 || fill.contains(Offset((x / side + .5) * art!.side, (y / side + .5) * art.side))) return s;
      near ??= s;
    }
    return near;
  }

  MapLine? _hitLine(Offset at, double px, double slack) {
    MapLine? best;
    var d = double.infinity;
    for (final l in map.lines) {
      final art = LineArt.of(l), reach = LineArt.coreWidth(l) / 2 + (slack + 1) / px;
      if (!art.bounds.inflate(slack / px).contains(at)) continue;
      final (x, _) = polylineDistance(at, art.center);
      if (x <= reach && x <= d) (best, d) = (l, x);
    }
    return best;
  }

  MapRealm? realmAt(Offset at) {
    for (final r in map.realms.reversed) {
      if (r.coast && map.land != null && !(scene.coast?.isLand(at.dx, at.dy) ?? true)) continue;
      final a = RealmArt.of(r);
      if (a.bounds.contains(at) && pointInPolygon(at, a.outline)) return r;
    }
    return null;
  }

  /// Bemalter Bereich eines Stempels um seine Mitte, ungedreht.
  static Rect drawnBox(MapStamp s) {
    final lib = StampLibrary.loaded, side = s.size * mapUnits;
    var b = const Rect.fromLTWH(0, 0, 1, 1);
    if (s.ownImage == null && lib != null && lib.has(s.asset)) b = lib[s.asset]!.bounds;
    return Rect.fromLTRB((b.left - .5) * side, (b.top - .5) * side, (b.right - .5) * side, (b.bottom - .5) * side);
  }

  Rect boundsOfItem(MapItem x) {
    switch (x) {
      case MapStamp s:
        final r = drawnBox(s);
        final m = posOf(s), a = s.degrees * math.pi / 180;
        return boundsOf([
          for (final o in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight])
            if (s.flip ? Offset(-o.dx, o.dy) : o case final q) m + Offset(q.dx * math.cos(a) - q.dy * math.sin(a), q.dx * math.sin(a) + q.dy * math.cos(a)),
        ]);
      case MapText t:
        return scene.textArt(t).bounds;
      case MapLine l:
        return LineArt.of(l).bounds;
      case MapRealm r:
        return RealmArt.of(r).bounds;
      default:
        return Rect.fromCircle(center: posOf(x), radius: 1);
    }
  }

  // ---- Malen: Land und Gelände ----

  /// Land oder Wasser entlang [a]–[b] mit Radius [r] auf [cells] malen. Gibt den geänderten Bereich zurück.
  static GridRect? paintLand(Uint8List cells, int cols, int rows, Size size, Offset a, Offset b, double r, {required bool land}) {
    final sx = size.width / cols, sy = size.height / rows, v = land ? 1 : 0;
    final x0 = ((math.min(a.dx, b.dx) - r) / sx).floor().clamp(0, cols), x1 = ((math.max(a.dx, b.dx) + r) / sx).ceil().clamp(0, cols);
    final y0 = ((math.min(a.dy, b.dy) - r) / sy).floor().clamp(0, rows), y1 = ((math.max(a.dy, b.dy) + r) / sy).ceil().clamp(0, rows);
    var changed = false;
    for (var j = y0; j < y1; j++) {
      for (var i = x0; i < x1; i++) {
        final k = j * cols + i;
        if (cells[k] == v || segmentDistance(Offset((i + .5) * sx, (j + .5) * sy), a, b) > r) continue;
        cells[k] = v;
        changed = true;
      }
    }
    return changed ? GridRect(x0, y0, x1, y1) : null;
  }

  /// Gelände [t] (null = Radierer) mit weichem Rand malen; anderes Gelände weicht zurück.
  static GridRect? paintTerrain(Map<Terrain, Uint8List> layers, int cols, int rows, Size size, Offset a, Offset b, double r, Terrain? t, double soft) {
    final sx = size.width / cols, sy = size.height / rows, core = 1 - .9 * soft;
    final x0 = ((math.min(a.dx, b.dx) - r) / sx).floor().clamp(0, cols), x1 = ((math.max(a.dx, b.dx) + r) / sx).ceil().clamp(0, cols);
    final y0 = ((math.min(a.dy, b.dy) - r) / sy).floor().clamp(0, rows), y1 = ((math.max(a.dy, b.dy) + r) / sy).ceil().clamp(0, rows);
    final mine = t == null ? null : layers.putIfAbsent(t, () => Uint8List(cols * rows));
    final others = [for (final e in layers.entries) if (e.key != t) e.value];
    var changed = false;
    for (var j = y0; j < y1; j++) {
      for (var i = x0; i < x1; i++) {
        final d = segmentDistance(Offset((i + .5) * sx, (j + .5) * sy), a, b) / r;
        if (d >= 1) continue;
        final u = d <= core ? 1.0 : (1 - d) / (1 - core), v = (u * u * (3 - 2 * u) * 15).round(), k = j * cols + i;
        if (mine != null && mine[k] < v) {
          mine[k] = v;
          changed = true;
        }
        for (final o in others) {
          if (o[k] > 15 - v) {
            o[k] = 15 - v;
            changed = true;
          }
        }
      }
    }
    return changed ? GridRect(x0, y0, x1, y1) : null;
  }

  // ---- Streuen ----

  final math.Random _rnd = math.Random();
  bool chance(double p) => _rnd.nextDouble() < p;

  List<String> stampsOf(ScatterSet s) => s == ScatterSet.own ? [set.stamp] : s.stamps;
  double sizeOf(ScatterSet s) => s == ScatterSet.own ? set.stampSize : s.size;

  /// Stempel im Kreis um [at] verteilen, mit Abstand zu vorhandenen. [ok]: weitere Bedingung je Stelle.
  bool scatterAt(Offset at, double radius, ScatterSet s, {required double density, required double mix, bool Function(Offset q)? ok}) {
    final names = stampsOf(s), base = sizeOf(s), gap = base * mapUnits * (1.5 - 1.05 * density);
    final near = <(double, double, double)>[];
    final reach = radius + base * mapUnits * 1.5;
    for (final o in map.stamps) {
      final q = posOf(o), d = q - at;
      if (d.dx.abs() < reach + o.size * mapUnits && d.dy.abs() < reach + o.size * mapUnits) near.add((q.dx, q.dy, o.size));
    }
    final paths = [
      if (set.keepPaths)
        for (final l in map.lines)
          if (l.kind != LineKind.border && LineArt.of(l).bounds.inflate(radius + 40).contains(at)) (LineArt.of(l).center, LineArt.coreWidth(l) / 2),
    ];
    final tries = (radius * radius / (gap * gap) * 5).clamp(6, 70).round();
    var any = false;
    for (var n = 0; n < tries; n++) {
      final a = _rnd.nextDouble() * 2 * math.pi, r = radius * math.sqrt(_rnd.nextDouble()), q = at + Offset(math.cos(a), math.sin(a)) * r;
      if (q.dx < 0 || q.dy < 0 || q.dx > size.width || q.dy > size.height) continue;
      final sz = base * (1 + (_rnd.nextDouble() * 2 - 1) * mix), foot = sz * mapUnits * .35;
      if (map.land != null && scene.coast != null) {
        final on = scene.coast!.isLand(q.dx - foot * .7, q.dy + foot) && scene.coast!.isLand(q.dx + foot * .7, q.dy + foot);
        if (on == s.atSea) continue;
      }
      if (ok != null && !ok(q)) continue;
      // Gleich große halten den gewählten Abstand, Burgen und Städte bleiben ganz frei.
      if (near.any((o) {
        final dx = o.$1 - q.dx, dy = (o.$2 - q.dy) * 1.25, min = math.max(gap, (o.$3 - base * 1.45) * mapUnits * .62);
        return dx * dx + dy * dy < min * min;
      })) {
        continue;
      }
      if (paths.any((l) => polylineDistance(q + Offset(0, foot * .8), l.$1).$1 < l.$2 + foot * .9)) continue;
      _insert(MapStamp(id: store.newId(), asset: names[_rnd.nextInt(names.length)], x: q.dx / size.width, y: q.dy / size.height, size: (sz * 10000).roundToDouble() / 10000));
      near.add((q.dx, q.dy, sz));
      any = true;
    }
    return any;
  }

  /// Vor allem einsetzen, was weiter unten steht und ihn verdecken muss: hintere Bäume liegen hinten.
  void _insert(MapStamp s) {
    final foot = s.y * size.height + s.size * mapUnits * .5, l = map.stamps;
    for (var i = 0; i < l.length; i++) {
      final o = l[i], reach = (s.size + o.size) * mapUnits * .6;
      if ((o.x - s.x).abs() * size.width < reach && (o.y - s.y).abs() * size.height < reach && o.y * size.height + o.size * mapUnits * .5 > foot) {
        l.insert(i, s);
        return;
      }
    }
    l.add(s);
  }

  bool eraseStampsAt(Offset at, double radius, {Set<String>? only}) {
    final n = map.stamps.length;
    map.stamps.removeWhere((s) => (posOf(s) - at).distance < radius && (only == null || only.contains(s.asset)));
    return map.stamps.length != n;
  }

  // ---- Vorgaben für Neues ----

  /// Farbe für ein neues Reich: die erste, die noch keines hat.
  int freeRealmColor() {
    final used = {for (final r in map.realms) r.color};
    return realmColors.firstWhere((c) => !used.contains(c), orElse: () => realmColors[map.realms.length % realmColors.length]);
  }

  MapText newText(Offset at, String text) {
    final (size, spacing, bend) = textDefaults(set.text);
    return MapText(id: store.newId(), text: text, x: at.dx, y: at.dy, kind: set.text, size: size, spacing: spacing, bend: bend);
  }

  static (double, double, double) textDefaults(TextKind k) => switch (k) {
    TextKind.sea => (46, 9, 30),
    TextKind.mountain => (40, 7, 24),
    TextKind.realm => (46, 18, 0),
    TextKind.place => (30, 2, 0),
  };

  /// Kachelgröße in Karten-Einheiten.
  double get cell => size.width / map.gridCols;
  static String stampName(String asset) => stampById(asset)?.name ?? '';
}
