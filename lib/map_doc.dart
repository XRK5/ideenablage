import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'i18n.dart';
import 'worldbuilding.dart' show defaultWorldId;

// Landkarten (ab 1.21.0, gezeichnete Karten ab 1.27.0): `maps/<id>.json`, Bilder in `maps/<id>/`.
//
// Gezeichnetes wird als Form gespeichert (Linien, Flächen, Raster), nie als fertiges Bild. So bleibt eine
// Karte klein im Abgleich, lässt sich später ändern und in jedem Stil und jeder Größe neu zeichnen.

/// Eine Karte ist immer so viele Einheiten breit, egal wie groß ihr Bild oder das Fenster ist.
/// Linien, Reiche und Schrift stehen in diesen Einheiten; Pins und Stempel relativ (0..1).
const mapUnits = 1600.0;

/// Kartenart: bestimmt, welche Werkzeuge und Ebenen es gibt.
enum MapKind {
  world,
  region,
  city,
  building,
  dungeon,

  /// Leer oder eigenes Bild (auch alle Karten von vor 1.27.0).
  free;

  static MapKind parse(Object? v) => values.asNameMap()[v] ?? free;
}

enum MapStyle {
  parchment,
  color,
  ink,
  blueprint;

  static MapStyle? parse(Object? v) => values.asNameMap()[v];
}

enum LineKind {
  river,
  road,
  trade,
  border;

  static LineKind parse(Object? v) => values.asNameMap()[v] ?? road;
}

enum TextKind {
  sea,
  mountain,
  realm,
  place;

  static TextKind parse(Object? v) => values.asNameMap()[v] ?? place;
}

enum Terrain {
  forest,
  grass,
  desert,
  snow,
  swamp,
  rock,
}

/// Ebenen, von oben nach unten in ihrer normalen Reihenfolge. Land und Gelände liegen immer ganz unten.
enum MapLayer {
  texts,
  pins,
  legend,
  stamps,
  lines,
  realms,
}

/// Zahl mit wenigen Nachkommastellen, ohne „.0“ (hält die Dateien klein).
num _short(double v, [int digits = 1]) {
  final f = digits == 1 ? 10 : 10000;
  final r = (v * f).roundToDouble() / f;
  return r == r.roundToDouble() ? r.round() : r;
}

double _num(dynamic v, double d) => v is num && v.isFinite ? v.toDouble() : d;
String? _str(dynamic v) => v is String ? v : null;

List<num> _points(List<Offset> ps) => [for (final p in ps) ...[_short(p.dx), _short(p.dy)]];
List<Offset> _parsePoints(dynamic v) => [
  if (v is List)
    for (var i = 0; i + 1 < v.length; i += 2)
      if (v[i] is num && v[i + 1] is num) Offset((v[i] as num).toDouble(), (v[i + 1] as num).toDouble()),
];

/// Ein einzelnes Teil auf der Karte. Beim Ändern im Editor wird immer eine Kopie geändert, damit der
/// Stand für „Rückgängig“ unberührt bleibt.
abstract interface class MapItem {
  String get id;
  MapItem clone();
  Map<String, dynamic> toJson();
}

/// Pin auf einer Karte. Position relativ zur Karte (0..1), damit sie bei jeder Bildgröße stimmt.
class MapPin implements MapItem {
  MapPin({required this.id, required this.x, required this.y, this.entryId, this.mapId, this.label = '', this.symbol, this.showName = true});
  @override
  final String id;
  double x, y;

  /// Idee, auf die der Pin zeigt (meist ein Ort).
  String? entryId;

  /// Detailkarte, zu der der Pin springt (Kontinent → Stadt).
  String? mapId;
  String label;

  /// Symbol statt Bild/Nadel (ab 1.23.0), Name aus der Symbol-Bibliothek.
  String? symbol;

  /// Name unter dem Pin (ab 1.27.0 abschaltbar).
  bool showName;

  @override
  MapPin clone() => MapPin(id: id, x: x, y: y, entryId: entryId, mapId: mapId, label: label, symbol: symbol, showName: showName);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    if (entryId != null) 'entryId': entryId,
    if (mapId != null) 'mapId': mapId,
    if (label.isNotEmpty) 'label': label,
    if (symbol != null) 'symbol': symbol,
    if (!showName) 'showName': false,
  };

  static MapPin? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    return MapPin(
      id: j['id'] as String,
      x: _num(j['x'], .5).clamp(0, 1),
      y: _num(j['y'], .5).clamp(0, 1),
      entryId: _str(j['entryId']),
      mapId: _str(j['mapId']),
      label: _str(j['label']) ?? '',
      symbol: _str(j['symbol']),
      showName: j['showName'] != false,
    );
  }
}

/// Gezeichneter Stempel auf einer Karte (ab 1.23.0): nur Verzierung, keine Idee.
/// Position relativ zur Karte (0..1), Größe als Anteil der Kartenbreite.
class MapStamp implements MapItem {
  MapStamp({
    required this.id,
    required this.asset,
    required this.x,
    required this.y,
    this.size = .08,
    this.rot = 0,
    this.snap = false,
    this.angle = 0,
    this.flip = false,
    this.tint,
  });
  @override
  final String id;

  /// Name des mitgelieferten Stempels oder [ownPrefix] + Dateiname eines eigenen Bildes.
  String asset;
  double x, y, size;

  /// Drehung in Vierteldrehungen im Uhrzeigersinn (0..3, ab 1.24.0).
  int rot;

  /// Freie Drehung in Grad, kommt zu [rot] dazu (ab 1.27.0).
  double angle;

  /// Gespiegelt (ab 1.27.0).
  bool flip;

  /// Eigene Strichfarbe (ab 1.27.0), sonst die des Kartenstils.
  int? tint;

  /// Richtet sich beim Setzen und Verschieben an den Kacheln der Karte aus (ab 1.24.0).
  bool snap;

  static const ownPrefix = 'bild:';
  static const minSize = .004, maxSize = .9;

  /// Dateiname im Ordner der Karte, wenn der Stempel ein eigenes Bild ist.
  String? get ownImage => asset.startsWith(ownPrefix) ? asset.substring(ownPrefix.length) : null;

  /// Ganze Drehung in Grad (0..360).
  double get degrees => (rot * 90 + angle) % 360;
  set degrees(double v) {
    final d = v % 360;
    final quarter = (d / 90).round();
    if ((d - quarter * 90).abs() < .05) {
      rot = quarter % 4;
      angle = 0;
    } else {
      rot = 0;
      angle = (d * 10).roundToDouble() / 10;
    }
  }

  @override
  MapStamp clone() =>
      MapStamp(id: id, asset: asset, x: x, y: y, size: size, rot: rot, snap: snap, angle: angle, flip: flip, tint: tint);

  MapStamp copyAs(String id) =>
      MapStamp(id: id, asset: asset, x: x, y: y, size: size, rot: rot, snap: snap, angle: angle, flip: flip, tint: tint);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'asset': asset,
    'x': x,
    'y': y,
    'size': size,
    if (rot != 0) 'rot': rot,
    if (angle != 0) 'angle': angle,
    if (flip) 'flip': true,
    if (tint != null) 'tint': tint,
    if (snap) 'snap': true,
  };

  static MapStamp? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String || j['asset'] is! String) return null;
    return MapStamp(
      id: j['id'] as String,
      asset: j['asset'] as String,
      x: _num(j['x'], .5).clamp(0, 1),
      y: _num(j['y'], .5).clamp(0, 1),
      size: _num(j['size'], .08).clamp(minSize, maxSize),
      rot: j['rot'] is int ? (j['rot'] as int) % 4 : 0,
      angle: _num(j['angle'], 0) % 360,
      flip: j['flip'] == true,
      tint: j['tint'] is int ? j['tint'] as int : null,
      snap: j['snap'] == true,
    );
  }
}

/// Fluss, Straße, Handelsweg oder Grenze (ab 1.27.0).
class MapLine implements MapItem {
  MapLine({
    required this.id,
    required this.kind,
    required this.points,
    this.width = 4,
    this.widen = false,
    this.curved = true,
    this.color,
  });
  @override
  final String id;
  LineKind kind;

  /// Punkte in Karten-Einheiten. Die Liste nie ändern, immer ersetzen.
  List<Offset> points;

  /// Strichbreite 1..20.
  double width;

  /// Fluss: an der Quelle schmal, zur Mündung (letzter Punkt) breiter.
  bool widen;
  bool curved;
  int? color;

  @override
  MapLine clone() => copyAs(id);
  MapLine copyAs(String id) =>
      MapLine(id: id, kind: kind, points: points, width: width, widen: widen, curved: curved, color: color);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'points': _points(points),
    'width': _short(width),
    if (widen) 'widen': true,
    if (!curved) 'curved': false,
    if (color != null) 'color': color,
  };

  static MapLine? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    final ps = _parsePoints(j['points']);
    if (ps.length < 2) return null;
    return MapLine(
      id: j['id'] as String,
      kind: LineKind.parse(j['kind']),
      points: ps,
      width: _num(j['width'], 4).clamp(.5, 60),
      widen: j['widen'] == true,
      curved: j['curved'] != false,
      color: j['color'] is int ? j['color'] as int : null,
    );
  }
}

/// Reich als farbige Fläche (ab 1.27.0), auf Wunsch mit einer Idee verknüpft.
class MapRealm implements MapItem {
  MapRealm({
    required this.id,
    required this.points,
    required this.color,
    this.name = '',
    this.entryId,
    this.alpha = .3,
    this.coast = true,
  });
  @override
  final String id;
  List<Offset> points;
  int color;
  String name;
  String? entryId;

  /// Deckkraft 0..1.
  double alpha;

  /// Endet an der Küste.
  bool coast;

  @override
  MapRealm clone() => copyAs(id);
  MapRealm copyAs(String id) =>
      MapRealm(id: id, points: points, color: color, name: name, entryId: entryId, alpha: alpha, coast: coast);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'points': _points(points),
    'color': color,
    if (name.isNotEmpty) 'name': name,
    if (entryId != null) 'entryId': entryId,
    'alpha': _short(alpha, 2),
    if (!coast) 'coast': false,
  };

  static MapRealm? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    final ps = _parsePoints(j['points']);
    if (ps.length < 3) return null;
    return MapRealm(
      id: j['id'] as String,
      points: ps,
      color: j['color'] is int ? j['color'] as int : 0xFFC44048,
      name: _str(j['name']) ?? '',
      entryId: _str(j['entryId']),
      alpha: _num(j['alpha'], .3).clamp(0, 1),
      coast: j['coast'] != false,
    );
  }
}

/// Freie Schrift auf der Karte (ab 1.27.0), gerade oder gebogen.
class MapText implements MapItem {
  MapText({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.kind = TextKind.place,
    this.size = 40,
    this.spacing = 2,
    this.angle = 0,
    this.bend = 0,
    this.color,
  });
  @override
  final String id;
  String text;

  /// Mitte der Schrift in Karten-Einheiten.
  double x, y;
  TextKind kind;

  /// Schriftgröße und Abstand der Buchstaben in Karten-Einheiten.
  double size, spacing;

  /// Drehung in Grad.
  double angle;

  /// Bogen in Grad: 0 gerade, positiv nach oben gewölbt.
  double bend;
  int? color;

  @override
  MapText clone() => copyAs(id);
  MapText copyAs(String id) =>
      MapText(id: id, text: text, x: x, y: y, kind: kind, size: size, spacing: spacing, angle: angle, bend: bend, color: color);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'x': _short(x),
    'y': _short(y),
    'kind': kind.name,
    'size': _short(size),
    'spacing': _short(spacing),
    if (angle != 0) 'angle': _short(angle),
    if (bend != 0) 'bend': _short(bend),
    if (color != null) 'color': color,
  };

  static MapText? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    return MapText(
      id: j['id'] as String,
      text: _str(j['text']) ?? '',
      x: _num(j['x'], mapUnits / 2),
      y: _num(j['y'], mapUnits / 2),
      kind: TextKind.parse(j['kind']),
      size: _num(j['size'], 40).clamp(6, 400),
      spacing: _num(j['spacing'], 2).clamp(-10, 400),
      angle: _num(j['angle'], 0),
      bend: _num(j['bend'], 0).clamp(-300, 300),
      color: j['color'] is int ? j['color'] as int : null,
    );
  }
}

/// Raster mit einem Wert je Zelle, das erst beim ersten Zugriff ausgepackt wird. Wird nie geändert, nur
/// ersetzt; der gepackte Text entsteht deshalb höchstens einmal.
class PackedGrid {
  PackedGrid(this.cols, this.rows, Uint8List cells, {this.bits = 1}) : _cells = cells;
  PackedGrid._packed(this.cols, this.rows, String code, this.bits) : _code = code;

  final int cols, rows;

  /// 1 = an/aus, 4 = Stärke 0..15.
  final int bits;
  Uint8List? _cells;
  String? _code;

  Uint8List get cells => _cells ??= _unpack();

  /// Gepackt als Text für die JSON-Datei.
  String get code => _code ??= base64.encode(zlib.encode(_pack()));

  Uint8List _pack() {
    final n = cols * rows, per = 8 ~/ bits, src = cells;
    final out = Uint8List((n + per - 1) ~/ per);
    if (bits == 1) {
      for (var i = 0; i < n; i++) {
        if (src[i] != 0) out[i >> 3] |= 0x80 >> (i & 7);
      }
    } else {
      for (var i = 0; i < n; i++) {
        out[i >> 1] |= (src[i] & 15) << (i.isEven ? 4 : 0);
      }
    }
    return out;
  }

  Uint8List _unpack() {
    final n = cols * rows, out = Uint8List(n);
    try {
      final src = zlib.decode(base64.decode(_code!));
      if (bits == 1) {
        for (var i = 0; i < n && (i >> 3) < src.length; i++) {
          out[i] = (src[i >> 3] >> (7 - (i & 7))) & 1;
        }
      } else {
        for (var i = 0; i < n && (i >> 1) < src.length; i++) {
          out[i] = i.isEven ? src[i >> 1] >> 4 : src[i >> 1] & 15;
        }
      }
    } catch (_) {
      // Beschädigt: leer statt gar keine Karte.
    }
    return out;
  }

  /// Text mit Größe davor: „500x375:…“.
  String toJson() => '${cols}x$rows:$code';

  static PackedGrid? parse(dynamic v, {int bits = 1}) {
    if (v is! String) return null;
    final m = RegExp(r'^(\d{1,4})x(\d{1,4}):').matchAsPrefix(v);
    if (m == null) return null;
    final c = int.parse(m[1]!), r = int.parse(m[2]!);
    if (c < 2 || r < 2 || c > 2000 || r > 2000) return null;
    return PackedGrid._packed(c, r, v.substring(m.end), bits);
  }
}

/// Wo Land ist (1) und wo Wasser (0). Die Küste daraus zeichnet die App selbst.
class LandMask {
  LandMask(this.grid);
  final PackedGrid grid;
  static const cols = 500;

  factory LandMask.filled(double aspect, {required bool land}) {
    final rows = (cols * aspect).round().clamp(50, 1500);
    final cells = Uint8List(cols * rows);
    if (land) cells.fillRange(0, cells.length, 1);
    return LandMask(PackedGrid(cols, rows, cells));
  }

  static LandMask? parse(dynamic v) {
    final g = PackedGrid.parse(v);
    return g == null ? null : LandMask(g);
  }
}

/// Gelände: je Art ein Raster mit der Stärke 0..15 (weicher Rand).
class TerrainGrid {
  TerrainGrid(this.cols, this.rows, this.layers);
  final int cols, rows;
  final Map<Terrain, PackedGrid> layers;
  static const defaultCols = 320;

  factory TerrainGrid.empty(double aspect) =>
      TerrainGrid(defaultCols, (defaultCols * aspect).round().clamp(32, 1000), const {});

  Map<String, dynamic> toJson() => {for (final e in layers.entries) e.key.name: e.value.toJson()};

  static TerrainGrid? parse(dynamic v) {
    if (v is! Map) return null;
    final layers = <Terrain, PackedGrid>{};
    for (final t in Terrain.values) {
      final g = PackedGrid.parse(v[t.name], bits: 4);
      if (g != null && (layers.isEmpty || (g.cols == layers.values.first.cols && g.rows == layers.values.first.rows))) layers[t] = g;
    }
    return layers.isEmpty ? null : TerrainGrid(layers.values.first.cols, layers.values.first.rows, layers);
  }
}

/// Maßstab und Legende. Unveränderlich, Änderungen über [copyWith].
class MapLegend {
  const MapLegend({this.legend = true, this.scale = true, this.box, this.bar, this.width = 600, this.unit = ''});
  final bool legend, scale;

  /// Linke obere Ecke von Legende und Maßstab in Karten-Einheiten; null = am unteren Rand.
  final Offset? box, bar;

  /// So viele [unit] ist die ganze Karte breit.
  final double width;
  final String unit;

  MapLegend copyWith({bool? legend, bool? scale, Offset? box, Offset? bar, double? width, String? unit}) => MapLegend(
    legend: legend ?? this.legend,
    scale: scale ?? this.scale,
    box: box ?? this.box,
    bar: bar ?? this.bar,
    width: width ?? this.width,
    unit: unit ?? this.unit,
  );

  Map<String, dynamic> toJson() => {
    if (!legend) 'legend': false,
    if (!scale) 'scale': false,
    if (box != null) 'box': _points([box!]),
    if (bar != null) 'bar': _points([bar!]),
    'width': _short(width, 2),
    'unit': unit,
  };

  static MapLegend? fromJson(dynamic j) {
    if (j is! Map) return null;
    return MapLegend(
      legend: j['legend'] != false,
      scale: j['scale'] != false,
      box: _parsePoints(j['box']).firstOrNull,
      bar: _parsePoints(j['bar']).firstOrNull,
      width: _num(j['width'], 600).clamp(.001, 1e9),
      unit: _str(j['unit']) ?? '',
    );
  }
}

/// Reihenfolge, Sichtbarkeit und Sperre der Ebenen. Unveränderlich.
class MapLayers {
  const MapLayers({this.order = MapLayer.values, this.hidden = const {}, this.locked = const {}});
  final List<MapLayer> order;
  final Set<MapLayer> hidden, locked;

  bool visible(MapLayer l) => !hidden.contains(l);

  /// Lässt sich gerade antippen und ändern.
  bool editable(MapLayer l) => !hidden.contains(l) && !locked.contains(l);

  static Set<MapLayer> _toggled(Set<MapLayer> s, MapLayer l) => s.contains(l) ? ({...s}..remove(l)) : {...s, l};
  MapLayers toggleHidden(MapLayer l) => MapLayers(order: order, hidden: _toggled(hidden, l), locked: locked);
  MapLayers toggleLocked(MapLayer l) => MapLayers(order: order, hidden: hidden, locked: _toggled(locked, l));
  MapLayers reordered(List<MapLayer> order) => MapLayers(order: order, hidden: hidden, locked: locked);

  bool get isDefault => hidden.isEmpty && locked.isEmpty && _sameOrder;
  bool get _sameOrder {
    for (var i = 0; i < order.length; i++) {
      if (order[i] != MapLayer.values[i]) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
    if (!_sameOrder) 'order': [for (final l in order) l.name],
    if (hidden.isNotEmpty) 'hidden': [for (final l in hidden) l.name],
    if (locked.isNotEmpty) 'locked': [for (final l in locked) l.name],
  };

  static MapLayers fromJson(dynamic j) {
    if (j is! Map) return const MapLayers();
    final names = MapLayer.values.asNameMap();
    List<MapLayer> read(String k) => [
      if (j[k] is List)
        for (final v in j[k] as List) ?names[v],
    ];
    final order = {...read('order')}.toList();
    if (order.isEmpty) return MapLayers(hidden: read('hidden').toSet(), locked: read('locked').toSet());
    // Neue Ebenen, die die gespeicherte Reihenfolge noch nicht kennt, an ihren üblichen Platz.
    for (final l in MapLayer.values) {
      if (order.contains(l)) continue;
      final before = MapLayer.values.take(l.index).where(order.contains).lastOrNull;
      order.insert(before == null ? 0 : order.indexOf(before) + 1, l);
    }
    return MapLayers(order: order, hidden: read('hidden').toSet(), locked: read('locked').toSet());
  }
}

class WorldMap {
  WorldMap({
    required this.id,
    required this.name,
    this.worldId = defaultWorldId,
    this.image,
    this.order = 0,
    DateTime? updatedAt,
    this.deleted = false,
    this.kind = MapKind.free,
    this.chosenStyle,
    this.aspect = .75,
    this.seed = 1,
    this.land,
    this.rough = .5,
    this.shoreLines = true,
    this.terrain,
    this.legend,
    this.layers = const MapLayers(),
    List<MapPin>? pins,
    List<MapStamp>? stamps,
    List<MapLine>? lines,
    List<MapRealm>? realms,
    List<MapText>? texts,
    Map<String, dynamic>? extra,
  }) : updatedAt = updatedAt ?? DateTime.now(),
       pins = pins ?? [],
       stamps = stamps ?? [],
       lines = lines ?? [],
       realms = realms ?? [],
       texts = texts ?? [],
       extra = extra ?? {};

  static const _known = {
    'id', 'name', 'worldId', 'image', 'order', 'updatedAt', 'deleted', //
    'kind', 'style', 'aspect', 'seed', 'land', 'rough', 'shoreLines', 'terrain', 'legend', 'layers',
    ...itemLists,
  };

  /// Listen, deren Teile beim Abgleich einzeln verglichen werden.
  static const itemLists = {'pins', 'stamps', 'lines', 'realms', 'texts'};

  final Map<String, dynamic> extra;
  final String id;
  String name;
  String worldId;

  /// Dateiname des Bildes im Ordner `maps/<id>/`; null = gezeichnete Karte.
  String? image;
  int order;
  DateTime updatedAt;
  bool deleted;

  MapKind kind;

  /// Gewählter Kartenstil; null bei Karten von vor 1.27.0, die dann aussehen wie bisher.
  MapStyle? chosenStyle;
  MapStyle get style => chosenStyle ?? MapStyle.parchment;

  /// Höhe durch Breite, für Karten ohne Bild.
  double aspect;

  /// Zufallszahl, aus der die Küste ihre Form bekommt (gleich auf allen Geräten).
  int seed;

  /// Land und Wasser; null = kein Meer gezeichnet, alles ist Land.
  LandMask? land;

  /// Wie zackig die Küste ist (0..1).
  double rough;

  /// Uferlinien im Wasser entlang der Küste.
  bool shoreLines;
  TerrainGrid? terrain;

  /// Maßstab und Legende; null = beides aus.
  MapLegend? legend;
  MapLayers layers;

  List<MapPin> pins;
  List<MapStamp> stamps;
  List<MapLine> lines;
  List<MapRealm> realms;
  List<MapText> texts;

  /// Eine Karte mit eigenem Untergrund: gezeichnet statt Bild.
  bool get isDrawn => image == null && (kind != MapKind.free || chosenStyle != null);

  /// Größe in Karten-Einheiten, wenn die Karte kein Bild hat.
  Size get drawnSize => Size(mapUnits, mapUnits * aspect);

  /// Zählt hoch, wenn der Inhalt von außen ersetzt wurde (Abgleich, Verwerfen): „Rückgängig“ beginnt dann neu.
  int revision = 0;

  /// Inhalt von [o] übernehmen, das Objekt bleibt dasselbe (offene Ansichten zeigen weiter darauf).
  void assignFrom(WorldMap o) {
    revision++;
    name = o.name;
    worldId = o.worldId;
    image = o.image;
    order = o.order;
    updatedAt = o.updatedAt;
    deleted = o.deleted;
    MapContent.of(o).applyTo(this);
    extra
      ..clear()
      ..addAll(o.extra);
  }

  /// Alles Gezeichnete, Pins und das Bild entfernen (Karte gelöscht).
  void clearContent() {
    image = null;
    land = null;
    terrain = null;
    legend = null;
    layers = const MapLayers();
    pins = [];
    stamps = [];
    lines = [];
    realms = [];
    texts = [];
  }

  /// Kacheln pro Bildbreite für das Ausrichten der Stempel (ab 1.24.0, in `extra`).
  int get gridCols {
    final v = extra['gridCols'];
    return v is int && v >= 4 && v <= 100 ? v : 20;
  }

  set gridCols(int v) => v == 20 ? extra.remove('gridCols') : extra['gridCols'] = v;

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'name': name,
    'worldId': worldId,
    if (image != null) 'image': image,
    'order': order,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deleted': deleted,
    if (kind != MapKind.free) 'kind': kind.name,
    if (chosenStyle != null) 'style': chosenStyle!.name,
    if (aspect != .75) 'aspect': _short(aspect, 4),
    if (seed != 1) 'seed': seed,
    if (land != null) 'land': land!.grid.toJson(),
    if (rough != .5) 'rough': _short(rough, 2),
    if (!shoreLines) 'shoreLines': false,
    if (terrain != null && terrain!.layers.isNotEmpty) 'terrain': terrain!.toJson(),
    if (legend != null) 'legend': legend!.toJson(),
    if (!layers.isDefault) 'layers': layers.toJson(),
    'pins': [for (final p in pins) p.toJson()],
    if (stamps.isNotEmpty) 'stamps': [for (final s in stamps) s.toJson()],
    if (lines.isNotEmpty) 'lines': [for (final l in lines) l.toJson()],
    if (realms.isNotEmpty) 'realms': [for (final r in realms) r.toJson()],
    if (texts.isNotEmpty) 'texts': [for (final t in texts) t.toJson()],
  };

  static WorldMap? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    List<T> list<T>(String key, T? Function(dynamic) read) => [
      if (j[key] is List)
        for (final v in j[key] as List) ?read(v),
    ];
    return WorldMap(
      id: id,
      name: j['name'] as String? ?? tr('Karte'),
      worldId: j['worldId'] as String? ?? defaultWorldId,
      image: j['image'] as String?,
      order: j['order'] as int? ?? 0,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      deleted: j['deleted'] as bool? ?? false,
      kind: MapKind.parse(j['kind']),
      chosenStyle: MapStyle.parse(j['style']),
      aspect: _num(j['aspect'], .75).clamp(.2, 5),
      seed: j['seed'] is int ? j['seed'] as int : 1,
      land: LandMask.parse(j['land']),
      rough: _num(j['rough'], .5).clamp(0, 1),
      shoreLines: j['shoreLines'] != false,
      terrain: TerrainGrid.parse(j['terrain']),
      legend: MapLegend.fromJson(j['legend']),
      layers: MapLayers.fromJson(j['layers']),
      pins: list('pins', MapPin.fromJson),
      stamps: list('stamps', MapStamp.fromJson),
      lines: list('lines', MapLine.fromJson),
      realms: list('realms', MapRealm.fromJson),
      texts: list('texts', MapText.fromJson),
      extra: {for (final e in j.entries) if (!_known.contains(e.key)) e.key: e.value},
    );
  }
}

/// Inhalt einer Karte zu einem Zeitpunkt (für Rückgängig, Wiederholen und Übernehmen). Teilt sich die
/// einzelnen Teile mit der Karte: Der Editor ändert nie ein Teil selbst, sondern ersetzt es durch eine
/// geänderte Kopie. So kosten auch 100 Schritte kaum Speicher.
class MapContent {
  MapContent.of(WorldMap m)
    : _kind = m.kind,
      _style = m.chosenStyle,
      _aspect = m.aspect,
      _seed = m.seed,
      _land = m.land,
      _rough = m.rough,
      _shoreLines = m.shoreLines,
      _terrain = m.terrain,
      _legend = m.legend,
      _layers = m.layers,
      _gridCols = m.gridCols,
      _pins = List.of(m.pins),
      _stamps = List.of(m.stamps),
      _lines = List.of(m.lines),
      _realms = List.of(m.realms),
      _texts = List.of(m.texts);

  final MapKind _kind;
  final MapStyle? _style;
  final double _aspect, _rough;
  final int _seed, _gridCols;
  final bool _shoreLines;
  final LandMask? _land;
  final TerrainGrid? _terrain;
  final MapLegend? _legend;
  final MapLayers _layers;
  final List<MapPin> _pins;
  final List<MapStamp> _stamps;
  final List<MapLine> _lines;
  final List<MapRealm> _realms;
  final List<MapText> _texts;

  void applyTo(WorldMap m) => m
    ..kind = _kind
    ..chosenStyle = _style
    ..aspect = _aspect
    ..seed = _seed
    ..land = _land
    ..rough = _rough
    ..shoreLines = _shoreLines
    ..terrain = _terrain
    ..legend = _legend
    ..layers = _layers
    ..gridCols = _gridCols
    ..pins = List.of(_pins)
    ..stamps = List.of(_stamps)
    ..lines = List.of(_lines)
    ..realms = List.of(_realms)
    ..texts = List.of(_texts);
}

/// Kleinstes Rechteck um [ps].
Rect boundsOf(Iterable<Offset> ps) {
  var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
  for (final p in ps) {
    if (p.dx < l) l = p.dx;
    if (p.dx > r) r = p.dx;
    if (p.dy < t) t = p.dy;
    if (p.dy > b) b = p.dy;
  }
  return l > r ? Rect.zero : Rect.fromLTRB(l, t, r, b);
}
