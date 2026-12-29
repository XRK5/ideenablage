import 'dart:ui';

import '../map_doc.dart';

/// Farben eines Kartenstils. Zeichenteile und Raster lesen nur hier, damit ein Stilwechsel nichts an der
/// Karte selbst ändert.
class MapLook {
  const MapLook({
    required this.sea,
    required this.shore,
    required this.shoreReach,
    required this.land,
    required this.mottle,
    required this.coast,
    required this.coastWidth,
    required this.rings,
    required this.ringColor,
    required this.ringWidth,
    required this.ink,
    required this.halo,
    required this.stampInk,
    required this.green,
    required this.stone,
    required this.house,
    required this.river,
    required this.riverEdge,
    required this.road,
    required this.roadEdge,
    required this.border,
    required this.terrain,
    required this.paper,
    required this.box,
  });

  /// Meer und wie sich die Farbe zum Ufer hin ändert (Zuschlag je Kanal am Ufer, Reichweite in Einheiten).
  final Color sea;
  final (double, double, double) shore;
  final double shoreReach;
  final Color land;

  /// Flecken auf Land und Meer, 0 = glatt.
  final (double land, double sea) mottle;
  final Color coast;
  final double coastWidth;

  /// Uferlinien: Abstand zum Ufer und Deckkraft.
  final List<(double, double)> rings;
  final Color ringColor;
  final double ringWidth;

  /// Schrift und ihr Rand.
  final Color ink, halo;

  /// Stempel: Striche und Füllung je Gruppe.
  final Color stampInk, green, stone, house;
  final Color river, riverEdge, road, roadEdge, border;

  /// Farbe und Deckkraft je Gelände.
  final Map<Terrain, (Color, double)> terrain;

  /// Wie stark die Papierstruktur durchscheint.
  final double paper;

  /// Füllung der Legende.
  final Color box;

  static MapLook of(MapStyle s) => switch (s) {
    MapStyle.parchment => parchment,
    MapStyle.color => colorful,
    MapStyle.ink => inkLook,
    MapStyle.blueprint => blueprint,
  };

  static const parchment = MapLook(
    sea: Color(0xFFC2BD95),
    shore: (-20, -18, -14),
    shoreReach: 26,
    land: Color(0xFFEBD6A9),
    mottle: (7, 6),
    coast: Color(0xFF3A2A1C),
    coastWidth: 2.6,
    rings: [(9, .6), (19, .42), (33, .26)],
    ringColor: Color(0xFF46504F),
    ringWidth: 1.3,
    ink: Color(0xFF3A281A),
    halo: Color(0xFFF1DFB6),
    stampInk: Color(0xFF30241A),
    green: Color(0xFFC4C492),
    stone: Color(0xFFECDEC0),
    house: Color(0xFFF4E6C4),
    river: Color(0xFF8FB0B5),
    riverEdge: Color(0xFF3F5A63),
    road: Color(0xFFF6E3B8),
    roadEdge: Color(0xFF5A3F26),
    border: Color(0xFF6B2A3E),
    terrain: {
      Terrain.forest: (Color(0xFF84925C), .46),
      Terrain.grass: (Color(0xFFA9B56C), .34),
      Terrain.desert: (Color(0xFFDEB260), .52),
      Terrain.snow: (Color(0xFFF6F3EC), .74),
      Terrain.swamp: (Color(0xFF70806C), .47),
      Terrain.rock: (Color(0xFFA39A8A), .42),
    },
    paper: 1,
    box: Color(0xFFF1DFB6),
  );

  static const colorful = MapLook(
    sea: Color(0xFF5C96B0),
    shore: (56, 52, 36),
    shoreReach: 46,
    land: Color(0xFFB0C47A),
    mottle: (30, 9),
    coast: Color(0xFF3C4A42),
    coastWidth: 2.2,
    rings: [],
    ringColor: Color(0xFFD8ECF0),
    ringWidth: 1.4,
    ink: Color(0xFF1E2A26),
    halo: Color(0xFFEEF3DF),
    stampInk: Color(0xFF262824),
    green: Color(0xFF4A7A42),
    stone: Color(0xFFC4C0B8),
    house: Color(0xFFECB284),
    river: Color(0xFF7DB6D2),
    riverEdge: Color(0xFF3C6F8C),
    road: Color(0xFFF3DFAE),
    roadEdge: Color(0xFF6B5030),
    border: Color(0xFF7A2338),
    terrain: {
      Terrain.forest: (Color(0xFF608E52), .86),
      Terrain.grass: (Color(0xFF9CC060), .8),
      Terrain.desert: (Color(0xFFE8CA82), .92),
      Terrain.snow: (Color(0xFFF4F7FA), .95),
      Terrain.swamp: (Color(0xFF7A8C66), .9),
      Terrain.rock: (Color(0xFFB3ADA2), .88),
    },
    paper: .35,
    box: Color(0xFFEEF3DF),
  );

  static const inkLook = MapLook(
    sea: Color(0xFFFCFCFB),
    shore: (0, 0, 0),
    shoreReach: 10,
    land: Color(0xFFFFFFFF),
    mottle: (0, 0),
    coast: Color(0xFF16161C),
    coastWidth: 3.4,
    rings: [(7, .85), (14, .65), (22.5, .47), (33, .33), (45, .2)],
    ringColor: Color(0xFF1E1E24),
    ringWidth: 1,
    ink: Color(0xFF16161C),
    halo: Color(0xFFFFFFFF),
    stampInk: Color(0xFF16161C),
    green: Color(0xFFFFFFFF),
    stone: Color(0xFFFFFFFF),
    house: Color(0xFFFFFFFF),
    river: Color(0xFFFFFFFF),
    riverEdge: Color(0xFF16161C),
    road: Color(0xFFFFFFFF),
    roadEdge: Color(0xFF16161C),
    border: Color(0xFF8A2F45),
    terrain: {
      Terrain.forest: (Color(0xFFDADADC), .8),
      Terrain.grass: (Color(0xFFF6F6F6), .6),
      Terrain.desert: (Color(0xFFFFFFFF), 0),
      Terrain.snow: (Color(0xFFFFFFFF), 0),
      Terrain.swamp: (Color(0xFFEDEDEF), .8),
      Terrain.rock: (Color(0xFFE6E6E8), .6),
    },
    paper: 0,
    box: Color(0xFFFFFFFF),
  );

  static const blueprint = MapLook(
    sea: Color(0xFF1A3E78),
    shore: (0, 0, 0),
    shoreReach: 10,
    land: Color(0xFF2A569A),
    mottle: (5, 5),
    coast: Color(0xFFF0F6FF),
    coastWidth: 2.4,
    rings: [(9, .45), (19, .25)],
    ringColor: Color(0xFFC8DEFA),
    ringWidth: 1.2,
    ink: Color(0xFFF0F6FF),
    halo: Color(0xFF1F4A8C),
    stampInk: Color(0xFFF0F6FF),
    green: Color(0xFF285496),
    stone: Color(0xFF285496),
    house: Color(0xFF285496),
    river: Color(0xFF28549A),
    riverEdge: Color(0xFFF0F6FF),
    road: Color(0xFF28549A),
    roadEdge: Color(0xFFCFE0F8),
    border: Color(0xFFFFD9DC),
    terrain: {
      Terrain.forest: (Color(0xFF3E74B0), .45),
      Terrain.grass: (Color(0xFF3568AC), .35),
      Terrain.desert: (Color(0xFF4A72AC), .4),
      Terrain.snow: (Color(0xFF7FA3D4), .45),
      Terrain.swamp: (Color(0xFF1F4888), .5),
      Terrain.rock: (Color(0xFF55749F), .4),
    },
    paper: .3,
    box: Color(0xFF1F4A8C),
  );
}

/// Fünf Strichfarben zum Auswählen (Stempel, Schrift); die erste ist die des Stils.
const mapInks = [0xFF30241A, 0xFF8C4A2F, 0xFF4A7A42, 0xFF2C62B0, 0xFF8F8B84];

/// Farben für Reiche.
const realmColors = [0xFFC44048, 0xFF2C62B0, 0xFF4A7A42, 0xFFB9862B, 0xFF7A4AA0];
