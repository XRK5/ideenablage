import 'i18n.dart';
import 'models.dart';

// Worldbuilding (ab 1.20.0): Welten, Ideen-Typen mit Steckbrief-Feldern, Beziehungen zwischen Ideen,
// Gliederung im Text und automatisch erkannte Namen.
//
// Alles ist freiwillig: Eine Idee ohne Typ ist eine ganz normale Idee wie vorher.

Map<String, dynamic> _unknown(Map<String, dynamic> j, Set<String> known) =>
    {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value};

/// Feste ID der ersten Welt. Kategorien ohne Welt-Kennzeichen gehören zu ihr, so werden alle
/// bisherigen Kategorien beim Update automatisch zur ersten Welt, ohne dass eine Datei sich ändert.
const defaultWorldId = 'default-world';

/// Eine Welt: oberste Ebene über den Kategorien (Datei `worlds/<id>.json`).
class World {
  World({
    required this.id,
    required this.name,
    required this.color,
    this.order = 0,
    DateTime? updatedAt,
    this.deleted = false,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        extra = extra ?? {};

  static const _known = {'id', 'name', 'color', 'order', 'updatedAt', 'deleted'};
  final Map<String, dynamic> extra;
  final String id;
  String name;
  int color;
  int order;
  DateTime updatedAt;
  bool deleted;

  /// Zeitalter der Welt in ihrer Reihenfolge (für die Welt-Zeitleiste, gespeichert in „eras“).
  List<Era> get eras => [
        if (extra['eras'] is List)
          for (final e in extra['eras'] as List) ?Era.fromJson(e),
      ];

  set eras(List<Era> list) => list.isEmpty ? extra.remove('eras') : extra['eras'] = [for (final e in list) e.toJson()];

  Era? era(String? id) => eras.where((e) => e.id == id).firstOrNull;

  /// Die erste Welt ohne eigene Datei (Name noch nie geändert).
  static World standard() => World(id: defaultWorldId, name: tr('Meine Ideen'), color: 0xFF818CF8, order: 0, updatedAt: DateTime(2000));

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'name': name,
        'color': color,
        'order': order,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
      };

  static World? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    return World(
      id: id,
      name: j['name'] as String? ?? tr('Welt'),
      color: j['color'] as int? ?? 0xFFFCD34D,
      order: j['order'] as int? ?? 0,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      deleted: j['deleted'] as bool? ?? false,
      extra: _unknown(j, _known),
    );
  }
}

/// Welt einer Kategorie (fehlt das Kennzeichen: die erste Welt).
String worldOfCategory(IdeaCategory? c) {
  final w = c?.extra['worldId'];
  return w is String && w.isNotEmpty ? w : defaultWorldId;
}

void setWorldOfCategory(IdeaCategory c, String worldId) {
  if (worldId == defaultWorldId) {
    c.extra.remove('worldId');
  } else {
    c.extra['worldId'] = worldId;
  }
}

/// Arten von Steckbrief-Feldern.
enum FieldKind { text, longText, number, choice, ref, image, worldDate }

extension FieldKindLabel on FieldKind {
  String get label => switch (this) {
        FieldKind.text => tr('Kurzer Text'),
        FieldKind.longText => tr('Langer Text'),
        FieldKind.number => tr('Zahl'),
        FieldKind.choice => tr('Auswahl'),
        FieldKind.ref => tr('Verweis auf Idee'),
        FieldKind.image => tr('Bild aus den Dateien'),
        FieldKind.worldDate => tr('Weltdatum (Zeitalter + Jahr)'),
      };
}

/// Ein Feld eines Steckbriefs, z. B. „Alter“ (Zahl) oder „Heimat“ (Verweis auf einen Ort).
class TypeField {
  TypeField({required this.id, required this.name, this.kind = FieldKind.text, List<String>? options, this.refType})
      : options = options ?? [];
  final String id;
  String name;
  FieldKind kind;

  /// Auswahl: die möglichen Werte.
  List<String> options;

  /// Verweis: nur Ideen dieses Typs anbieten (null = alle).
  String? refType;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        if (options.isNotEmpty) 'options': options,
        if (refType != null) 'refType': refType,
      };

  static TypeField? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    return TypeField(
      id: j['id'] as String,
      name: j['name'] as String? ?? '',
      kind: FieldKind.values.asNameMap()[j['kind']] ?? FieldKind.text,
      options: [if (j['options'] is List) for (final o in j['options'] as List) if (o is String) o],
      refType: j['refType'] as String?,
    );
  }

  TypeField copy() => TypeField(id: id, name: name, kind: kind, options: [...options], refType: refType);
}

/// Ideen-Typ (Figur, Ort …). Die Standard-Typen stehen im Code; wer sie ändert oder eigene anlegt,
/// bekommt eine Datei `types/<id>.json`, die mit abgeglichen wird.
class EntryType {
  EntryType({
    required this.id,
    required this.name,
    required this.color,
    this.icon = 'star',
    List<TypeField>? fields,
    this.order = 100,
    DateTime? updatedAt,
    this.deleted = false,
    Map<String, dynamic>? extra,
  })  : fields = fields ?? [],
        updatedAt = updatedAt ?? DateTime.now(),
        extra = extra ?? {};

  static const _known = {'id', 'name', 'color', 'icon', 'fields', 'order', 'updatedAt', 'deleted'};
  final Map<String, dynamic> extra;
  final String id;
  String name;
  int color;

  /// Name des Symbols (siehe [typeIcons] in der Oberfläche).
  String icon;
  List<TypeField> fields;
  int order;
  DateTime updatedAt;
  bool deleted;

  bool get isBuiltIn => builtInTypeIds.contains(id);

  TypeField? field(String id) {
    for (final f in fields) {
      if (f.id == id) return f;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'name': name,
        'color': color,
        'icon': icon,
        'fields': [for (final f in fields) f.toJson()],
        'order': order,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
      };

  static EntryType? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    return EntryType(
      id: id,
      name: j['name'] as String? ?? '',
      color: j['color'] as int? ?? 0xFFA5B4FC,
      icon: j['icon'] as String? ?? 'star',
      fields: [if (j['fields'] is List) for (final f in j['fields'] as List) ?TypeField.fromJson(f)],
      order: j['order'] as int? ?? 100,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      deleted: j['deleted'] as bool? ?? false,
      extra: _unknown(j, _known),
    );
  }

  EntryType copy() => EntryType(
        id: id,
        name: name,
        color: color,
        icon: icon,
        fields: [for (final f in fields) f.copy()],
        order: order,
        updatedAt: updatedAt,
        deleted: deleted,
        extra: Map.of(extra),
      );
}

const builtInTypeIds = ['figur', 'ort', 'volk', 'organisation', 'kreatur', 'gegenstand', 'ereignis', 'regelwerk', 'kultur'];

/// Die acht Standard-Typen. Namen werden beim Aufruf übersetzt.
List<EntryType> builtInTypes() {
  TypeField f(String id, String name, [FieldKind kind = FieldKind.text, List<String>? options, String? refType]) =>
      TypeField(id: id, name: name, kind: kind, options: options, refType: refType);
  final old = DateTime(2000);
  return [
    EntryType(id: 'figur', name: tr('Figur'), color: 0xFFA5B4FC, icon: 'person', order: 0, updatedAt: old, fields: [
      f('portrait', tr('Porträt'), FieldKind.image),
      f('rolle', tr('Rolle')),
      f('alter', tr('Alter'), FieldKind.number),
      f('aussehen', tr('Aussehen'), FieldKind.longText),
      f('wesen', tr('Wesen'), FieldKind.longText),
      f('ziele', tr('Ziele'), FieldKind.longText),
      f('aengste', tr('Ängste'), FieldKind.longText),
      f('heimat', tr('Heimat'), FieldKind.ref, null, 'ort'),
      f('volk', tr('Volk'), FieldKind.ref, null, 'volk'),
      f('status', tr('Status'), FieldKind.choice, [tr('lebt'), tr('tot'), tr('verschollen'), tr('unbekannt')]),
      f('geburt', tr('Geburt'), FieldKind.worldDate),
      f('tod', tr('Tod'), FieldKind.worldDate),
    ]),
    EntryType(id: 'ort', name: tr('Ort'), color: 0xFF67E8F9, icon: 'place', order: 1, updatedAt: old, fields: [
      f('bild', tr('Bild'), FieldKind.image),
      f('art', tr('Art'), FieldKind.choice,
          [tr('Stadt'), tr('Dorf'), tr('Burg'), tr('Gebäude'), tr('Region'), tr('Reich'), tr('Wildnis'), tr('Andere')]),
      f('liegt_in', tr('Liegt in'), FieldKind.ref, null, 'ort'),
      f('herrscher', tr('Herrscher'), FieldKind.ref, null, 'figur'),
      f('bevoelkerung', tr('Bevölkerung')),
      f('klima', tr('Klima')),
      f('besonderes', tr('Besonderes'), FieldKind.longText),
    ]),
    EntryType(id: 'volk', name: tr('Volk'), color: 0xFFFCD34D, icon: 'groups', order: 2, updatedAt: old, fields: [
      f('lebensraum', tr('Lebensraum'), FieldKind.ref, null, 'ort'),
      f('anfuehrer', tr('Anführer'), FieldKind.ref, null, 'figur'),
      f('sprache', tr('Sprache')),
      f('glaube', tr('Glaube')),
      f('merkmale', tr('Merkmale'), FieldKind.longText),
    ]),
    EntryType(id: 'organisation', name: tr('Organisation'), color: 0xFFC4B5FD, icon: 'shield', order: 3, updatedAt: old, fields: [
      f('symbol', tr('Symbol'), FieldKind.image),
      f('art', tr('Art')),
      f('sitz', tr('Sitz'), FieldKind.ref, null, 'ort'),
      f('anfuehrer', tr('Anführer'), FieldKind.ref, null, 'figur'),
      f('ziele', tr('Ziele'), FieldKind.longText),
    ]),
    EntryType(id: 'kreatur', name: tr('Kreatur'), color: 0xFF86EFAC, icon: 'pets', order: 4, updatedAt: old, fields: [
      f('bild', tr('Bild'), FieldKind.image),
      f('lebensraum', tr('Lebensraum'), FieldKind.ref, null, 'ort'),
      f('groesse', tr('Größe')),
      f('gefahr', tr('Gefahr'), FieldKind.choice, [tr('harmlos'), tr('gefährlich'), tr('tödlich')]),
      f('faehigkeiten', tr('Fähigkeiten'), FieldKind.longText),
    ]),
    EntryType(id: 'gegenstand', name: tr('Gegenstand'), color: 0xFFF0ABFC, icon: 'diamond', order: 5, updatedAt: old, fields: [
      f('bild', tr('Bild'), FieldKind.image),
      f('art', tr('Art')),
      f('besitzer', tr('Besitzer'), FieldKind.ref, null, 'figur'),
      f('herkunft', tr('Herkunft'), FieldKind.ref, null, 'ort'),
      f('kraefte', tr('Kräfte'), FieldKind.longText),
    ]),
    EntryType(id: 'ereignis', name: tr('Ereignis'), color: 0xFFF9A8D4, icon: 'event', order: 6, updatedAt: old, fields: [
      f('weltdatum', tr('Weltdatum'), FieldKind.worldDate),
      f('bis', tr('Bis'), FieldKind.worldDate),
      f('ort', tr('Ort'), FieldKind.ref, null, 'ort'),
      f('beteiligte', tr('Beteiligte'), FieldKind.ref, null, 'figur'),
      f('folgen', tr('Folgen'), FieldKind.longText),
    ]),
    EntryType(id: 'regelwerk', name: tr('Regelwerk'), color: 0xFFFDBA74, icon: 'book', order: 7, updatedAt: old, fields: [
      f('quelle', tr('Quelle')),
      f('kosten', tr('Kosten')),
      f('grenzen', tr('Grenzen'), FieldKind.longText),
      f('wer', tr('Wer kann es')),
    ]),
    // Vorlage von Rick (v1.21.0).
    EntryType(id: 'kultur', name: tr('Kultur'), color: 0xFFFDBA74, icon: 'language', order: 8, updatedAt: old, fields: [
      f('bild', tr('Bild'), FieldKind.image),
      f('name', tr('Name')),
      f('beschreibung', tr('Beschreibung'), FieldKind.longText),
      f('teil', tr('Teil dieser Kultur'), FieldKind.ref),
    ]),
  ];
}

/// Arten von Beziehungen mit fester Farbe.
const relationKinds = ['familie', 'freundschaft', 'liebe', 'feindschaft', 'mentor', 'dienst', 'rivale', 'andere'];

String relationKindLabel(String k) => switch (k) {
      'familie' => tr('Familie'),
      'freundschaft' => tr('Freundschaft'),
      'liebe' => tr('Liebe'),
      'feindschaft' => tr('Feindschaft'),
      'mentor' => tr('Mentor'),
      'dienst' => tr('Dienst/Treue'),
      'rivale' => tr('Rivale'),
      _ => tr('Andere'),
    };

int relationKindColor(String k) => switch (k) {
      'familie' => 0xFF2DD4BF,
      'freundschaft' => 0xFF60A5FA,
      'liebe' => 0xFFF472B6,
      'feindschaft' => 0xFFF87171,
      'mentor' => 0xFFFCD34D,
      'dienst' => 0xFFA78BFA,
      'rivale' => 0xFFFB923C,
      _ => 0xFF9CA3AF,
    };

/// Beziehung zwischen zwei Ideen (meist Figuren). Gespeichert wird sie in der Idee, in der sie
/// angelegt wurde; angezeigt wird sie in beiden und in jedem Beziehungsnetz der Welt.
class Relation {
  Relation({required this.id, required this.to, this.kind = 'andere', this.label = '', this.back = ''});
  final String id;

  /// Andere Idee.
  final String to;
  String kind;

  /// Beschriftung aus Sicht dieser Idee („Bruder von“) und aus Sicht der anderen („Schwester von“).
  String label;
  String back;

  Map<String, dynamic> toJson() => {
        'id': id,
        'to': to,
        'kind': kind,
        if (label.isNotEmpty) 'label': label,
        if (back.isNotEmpty) 'back': back,
      };

  static Relation? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String || j['to'] is! String) return null;
    return Relation(
      id: j['id'] as String,
      to: j['to'] as String,
      kind: j['kind'] as String? ?? 'andere',
      label: j['label'] as String? ?? '',
      back: j['back'] as String? ?? '',
    );
  }
}

/// Beziehung aus Sicht einer bestimmten Idee (für Anzeige in beiden Richtungen).
class RelationView {
  RelationView({required this.owner, required this.relation, required this.other, required this.outgoing});

  /// Idee, in der die Beziehung gespeichert ist.
  final Entry owner;
  final Relation relation;

  /// Die jeweils andere Idee.
  final Entry other;

  /// true = aus Sicht des Besitzers.
  final bool outgoing;

  String get label {
    // [Relation.label] sagt, was der Besitzer für die andere Idee ist, [Relation.back] umgekehrt.
    // Angezeigt wird, was [other] für die betrachtete Idee ist.
    final own = outgoing ? relation.back : relation.label;
    return own.isNotEmpty ? own : relationKindLabel(relation.kind);
  }
}

// ---- Steckbrief-Werte in der Idee (entry.json: „typeId“, „fields“, „parentId“, „relations“, „noAutoNames“) ----

extension EntryWorldbuilding on Entry {
  String? get typeId {
    final t = extra['typeId'];
    return t is String && t.isNotEmpty ? t : null;
  }

  set typeId(String? id) => id == null || id.isEmpty ? extra.remove('typeId') : extra['typeId'] = id;

  /// Symbol aus der eingebauten Bibliothek (ab 1.23.0), wird ohne Bild statt der Anfangsbuchstaben gezeigt.
  String? get symbol {
    final s = extra['symbol'];
    return s is String && s.isNotEmpty ? s : null;
  }

  set symbol(String? id) => id == null || id.isEmpty ? extra.remove('symbol') : extra['symbol'] = id;

  /// Feldwerte: Text bzw. Zahl als String, Verweise als Liste von Ideen-IDs.
  Map<String, dynamic> get fieldValues {
    final f = extra['fields'];
    if (f is Map<String, dynamic>) return f;
    final m = <String, dynamic>{};
    extra['fields'] = m;
    return m;
  }

  String fieldText(String id) {
    final v = extra['fields'] is Map ? (extra['fields'] as Map)[id] : null;
    return v is String ? v : (v is num ? '$v' : '');
  }

  List<String> fieldRefs(String id) {
    final v = extra['fields'] is Map ? (extra['fields'] as Map)[id] : null;
    if (v is List) return [for (final x in v) if (x is String && x.isNotEmpty) x];
    return const [];
  }

  void setField(String id, Object? value) {
    final m = fieldValues;
    final empty = value == null || (value is String && value.trim().isEmpty) || (value is List && value.isEmpty);
    if (empty) {
      m.remove(id);
    } else {
      m[id] = value;
    }
    if (m.isEmpty) extra.remove('fields');
  }

  /// „Teil von“: übergeordnete Idee (z. B. „Feuermagie“ ist Teil von „Magiesystem“).
  String? get parentId {
    final t = extra['parentId'];
    return t is String && t.isNotEmpty ? t : null;
  }

  set parentId(String? id) => id == null || id.isEmpty ? extra.remove('parentId') : extra['parentId'] = id;

  List<Relation> get relations => [
        if (extra['relations'] is List)
          for (final r in extra['relations'] as List) ?Relation.fromJson(r),
      ];

  set relations(List<Relation> list) =>
      list.isEmpty ? extra.remove('relations') : extra['relations'] = [for (final r in list) r.toJson()];

  /// Namen im Text dieser Idee nicht automatisch erkennen.
  bool get noAutoNames => extra['noAutoNames'] == true;
  set noAutoNames(bool v) => v ? extra['noAutoNames'] = true : extra.remove('noAutoNames');
}

// ---- Gliederung ----

/// Überschrift im Ideentext: Zeile, die mit # beginnt (## = Unterpunkt).
class OutlineItem {
  OutlineItem(this.level, this.title, this.offset);
  final int level;
  final String title;

  /// Position der Zeile im Text.
  final int offset;
}

List<OutlineItem> outlineOf(String text) {
  final out = <OutlineItem>[];
  var pos = 0;
  for (final line in text.split('\n')) {
    final m = RegExp(r'^(#{1,4})\s+(.+?)\s*$').firstMatch(line);
    if (m != null) out.add(OutlineItem(m.group(1)!.length, m.group(2)!, pos));
    pos += line.length + 1;
  }
  return out;
}

// ---- Namen erkennen ----

/// Ein erkannter Name im Text.
class NameHit {
  NameHit(this.start, this.end, this.entryId);
  final int start, end;
  final String entryId;
}

/// Sucht Titel anderer Ideen als ganze Wörter im Text. Groß-/Kleinschreibung muss stimmen,
/// längere Namen gehen vor („König Thalor“ vor „Thalor“). Titel unter 3 Zeichen werden ignoriert.
class NameMatcher {
  NameMatcher(Map<String, String> titleToId) {
    final names = titleToId.keys.where((t) => t.trim().length >= 3).toList()..sort((a, b) => b.length.compareTo(a.length));
    _ids = titleToId;
    if (names.isEmpty) return;
    final alt = names.map(RegExp.escape).join('|');
    // Ein angehängtes „s“ (Genitiv: „Arins Schwert“) zählt mit.
    _re = RegExp('(?<![\\p{L}\\p{N}_])($alt)s?(?![\\p{L}\\p{N}_])', unicode: true);
  }

  late final Map<String, String> _ids;
  RegExp? _re;

  bool get isEmpty => _re == null;

  List<NameHit> find(String text, {String? exceptId}) {
    final re = _re;
    if (re == null || text.isEmpty) return const [];
    return [
      for (final m in re.allMatches(text))
        if (_ids[m.group(1)] != exceptId) NameHit(m.start, m.end, _ids[m.group(1)]!),
    ];
  }
}

// ---- Welt-Zeitleiste (ab 1.21.0) ----

/// Zeitalter einer Welt, z. B. „nach dem Fall“ (Kurzzeichen „n. F.“).
class Era {
  Era({required this.id, required this.name, this.short = '', this.backwards = false});
  final String id;
  String name;
  String short;

  /// Jahre zählen rückwärts (z. B. „v. F.“: 300 v. F. liegt vor 100 v. F.).
  bool backwards;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, if (short.isNotEmpty) 'short': short, if (backwards) 'backwards': true};

  static Era? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    return Era(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        backwards: j['backwards'] == true);
  }

  String get label => short.isNotEmpty ? short : name;
}

/// Weltdatum: Zeitalter + Jahr. In der Idee als Text `Zeitalter-ID|Jahr` gespeichert.
class WorldDate {
  const WorldDate(this.eraId, this.year);
  final String eraId;
  final int year;

  static WorldDate? parse(String raw) {
    final i = raw.indexOf('|');
    if (i < 0) return null;
    final y = int.tryParse(raw.substring(i + 1).trim());
    return y == null ? null : WorldDate(raw.substring(0, i), y);
  }

  String get raw => '$eraId|$year';

  /// „245 n. F.“; ohne bekanntes Zeitalter nur „Jahr 245“.
  String format(World? w) {
    final e = w?.era(eraId);
    return e == null ? tr('Jahr {0}', {'0': year}) : '$year ${e.label}';
  }

  /// Sortierschlüssel: zuerst das Zeitalter (Reihenfolge in der Welt), dann das Jahr.
  (int, int) key(World? w) {
    final i = w?.eras.indexWhere((e) => e.id == eraId) ?? -1;
    return (i < 0 ? 1 << 20 : i, position(w));
  }

  /// Jahr auf der Zeitachse: in rückwärts zählenden Zeitaltern negativ, damit früher = kleiner.
  int position(World? w) => (w?.era(eraId)?.backwards ?? false) ? -year : year;
}

/// Anzeige eines Weltdatum-Felds; alte Werte als freier Text bleiben lesbar.
String worldDateText(String raw, World? w) => WorldDate.parse(raw)?.format(w) ?? raw;

// ---- Landkarten (ab 1.21.0): `maps/<id>.json`, Bild in `maps/<id>/` ----

/// Pin auf einer Karte. Position relativ zum Bild (0..1), damit sie bei jeder Bildgröße stimmt.
class MapPin {
  MapPin({required this.id, required this.x, required this.y, this.entryId, this.mapId, this.label = '', this.symbol});
  final String id;
  double x, y;

  /// Idee, auf die der Pin zeigt (meist ein Ort).
  String? entryId;

  /// Detailkarte, zu der der Pin springt (Kontinent → Stadt).
  String? mapId;
  String label;

  /// Symbol statt Bild/Nadel (ab 1.23.0), Name aus der Symbol-Bibliothek.
  String? symbol;

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        if (entryId != null) 'entryId': entryId,
        if (mapId != null) 'mapId': mapId,
        if (label.isNotEmpty) 'label': label,
        if (symbol != null) 'symbol': symbol,
      };

  static MapPin? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String) return null;
    double n(dynamic v) => v is num ? v.toDouble().clamp(0, 1) : .5;
    return MapPin(
      id: j['id'] as String,
      x: n(j['x']),
      y: n(j['y']),
      entryId: j['entryId'] as String?,
      mapId: j['mapId'] as String?,
      label: j['label'] as String? ?? '',
      symbol: j['symbol'] is String ? j['symbol'] as String : null,
    );
  }
}

/// Gezeichneter Stempel auf einer Karte (ab 1.23.0): nur Verzierung, keine Idee.
/// Position relativ zum Bild (0..1), Größe als Anteil der Bildbreite.
class MapStamp {
  MapStamp({required this.id, required this.asset, required this.x, required this.y, this.size = .08, this.rot = 0, this.snap = false});
  final String id;
  String asset;
  double x, y, size;

  /// Drehung in Vierteldrehungen im Uhrzeigersinn (0..3, ab 1.24.0).
  int rot;

  /// Richtet sich beim Setzen und Verschieben an den Kacheln der Karte aus (ab 1.24.0).
  bool snap;

  Map<String, dynamic> toJson() => {
        'id': id,
        'asset': asset,
        'x': x,
        'y': y,
        'size': size,
        if (rot != 0) 'rot': rot,
        if (snap) 'snap': true,
      };

  static MapStamp? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! String || j['asset'] is! String) return null;
    double n(dynamic v, double d) => v is num ? v.toDouble() : d;
    return MapStamp(
      id: j['id'] as String,
      asset: j['asset'] as String,
      x: n(j['x'], .5).clamp(0, 1),
      y: n(j['y'], .5).clamp(0, 1),
      size: n(j['size'], .08).clamp(.01, .5),
      rot: j['rot'] is int ? (j['rot'] as int) % 4 : 0,
      snap: j['snap'] == true,
    );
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
    List<MapPin>? pins,
    List<MapStamp>? stamps,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        pins = pins ?? [],
        stamps = stamps ?? [],
        extra = extra ?? {};

  static const _known = {'id', 'name', 'worldId', 'image', 'order', 'updatedAt', 'deleted', 'pins', 'stamps'};
  final Map<String, dynamic> extra;
  final String id;
  String name;
  String worldId;

  /// Dateiname des Bildes im Ordner `maps/<id>/`.
  String? image;
  int order;
  DateTime updatedAt;
  bool deleted;
  List<MapPin> pins;
  List<MapStamp> stamps;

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
    pins = o.pins;
    stamps = o.stamps;
    extra
      ..clear()
      ..addAll(o.extra);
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
        'pins': [for (final p in pins) p.toJson()],
        if (stamps.isNotEmpty) 'stamps': [for (final s in stamps) s.toJson()],
      };

  static WorldMap? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    return WorldMap(
      id: id,
      name: j['name'] as String? ?? tr('Karte'),
      worldId: j['worldId'] as String? ?? defaultWorldId,
      image: j['image'] as String?,
      order: j['order'] as int? ?? 0,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      deleted: j['deleted'] as bool? ?? false,
      pins: [if (j['pins'] is List) for (final p in j['pins'] as List) ?MapPin.fromJson(p)],
      stamps: [if (j['stamps'] is List) for (final s in j['stamps'] as List) ?MapStamp.fromJson(s)],
      extra: _unknown(j, _known),
    );
  }
}
