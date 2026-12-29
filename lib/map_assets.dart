import 'i18n.dart';

part 'map_assets_data.dart';

/// Eingebaute Symbole und Karten-Stempel (ab 1.23.0). Herkunft und Lizenzen: CREDITS.md.
///
/// - Symbole: game-icons.net (CC BY 3.0), als weiße PNGs in `assets/symbols/`, werden eingefärbt.
/// - Stempel und Pergament: Kenney „Cartography Pack“ (CC0). Stempel als Vektorzeichnung in
///   `assets/map_art/stamps.txt` (gezeichnet von `ui/map_art.dart`), Pergament in `assets/parchment/`.

class MapSymbol {
  const MapSymbol(this.id, this.de, this.en);
  final String id, de, en;
  String get name => I18n.lang == 'de' ? de : en;
  String get asset => 'assets/symbols/$id.png';
}

class SymbolGroup {
  const SymbolGroup(this.id, this.de, this.en, this.symbols);
  final String id, de, en;
  final List<MapSymbol> symbols;
  String get name => I18n.lang == 'de' ? de : en;
}

class MapStampAsset {
  const MapStampAsset(this.id, this.group, this.de, this.en);
  final String id, group, de, en;
  String get name => I18n.lang == 'de' ? de : en;
}

List<SymbolGroup> get symbolGroups => _symbolGroups;
List<MapStampAsset> get mapStamps => _stamps;

final Map<String, MapSymbol> _symbolById = {for (final g in _symbolGroups) for (final s in g.symbols) s.id: s};
final Map<String, MapStampAsset> _stampById = {for (final s in _stamps) s.id: s};

/// Symbol zu einem gespeicherten Namen; `null`, wenn es (z. B. aus einer neueren Version) unbekannt ist.
MapSymbol? symbolById(String? id) => id == null ? null : _symbolById[id];
MapStampAsset? stampById(String? id) => id == null ? null : _stampById[id];

/// Gruppen der Stempel in Anzeige-Reihenfolge.
const stampGroups = ['bauten', 'natur', 'zeichen'];

/// Leere Pergament-Hintergründe für neue Karten.
class Parchment {
  const Parchment(this.file, this.de, this.en);
  final String file, de, en;
  String get name => I18n.lang == 'de' ? de : en;
  String get asset => 'assets/parchment/$file';
}

const parchments = [
  Parchment('parchmentBasic.jpg', 'Pergament', 'Parchment'),
  Parchment('parchmentFolded.jpg', 'Pergament, gefaltet', 'Parchment, folded'),
  Parchment('parchmentAncient.jpg', 'Pergament, alt', 'Parchment, ancient'),
];

/// Zeichner der mitgelieferten game-icons (Ordnernamen im game-icons-Repo → Name laut dessen license.txt).
const symbolAuthors = [
  'Lorc', 'Delapouite', 'Skoll', 'Sbed', 'Carl Olsen', 'Caro Asercion', 'Willdabeast', 'Kier Heyl',
  'DarkZaitzev', 'Lucas', 'Zeromancer', 'Cathelineau',
];

/// Beispielkarte: Stempel-Positionen auf dem Pergament (x, y, Größe).
const sampleStamps = <(String, double, double, double)>[
  ('rocksMountain', .14, .16, .09), ('rocksMountain', .22, .12, .1), ('rocksTall', .3, .18, .08),
  ('rocksMountain', .19, .25, .08), ('vulcano', .82, .16, .11), ('compass', .86, .84, .12),
  ('castle', .5, .3, .12), ('houses', .4, .4, .08), ('houseChimney', .58, .42, .06), ('mill', .64, .36, .06),
  ('church', .46, .5, .07), ('well', .53, .52, .05),
  ('treePines', .14, .5, .08), ('treePine', .1, .58, .07), ('treePines', .2, .62, .08), ('treePineTall', .26, .54, .08),
  ('treePines', .12, .72, .07), ('lake', .34, .7, .16), ('bridge', .5, .7, .07),
  ('lighthouse', .78, .58, .07), ('ship', .88, .66, .08), ('dock', .74, .68, .06),
  ('ruins', .66, .82, .08), ('graveyard', .54, .86, .07), ('tower', .3, .86, .08), ('campfire', .42, .9, .06),
  ('palm', .9, .4, .07), ('palmLarge', .84, .46, .06), ('rocks', .7, .2, .05), ('watchtower', .64, .14, .06),
];
