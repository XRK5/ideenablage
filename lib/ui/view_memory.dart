import 'package:flutter/widgets.dart';

import '../store.dart';

/// Gruppen der Einstellungen.
enum SettingsGroup { general, ideas, calendar, data }

/// Merkt sich, wo man in jeder Ansicht war (Suche, Ausschnitt, Zoom, Monat …), solange die App läuft.
/// So steht nach einem Wechsel zwischen den Bereichen alles wieder da, wo man es verlassen hat.
class ViewMemory {
  static final _all = Expando<ViewMemory>();
  static ViewMemory of(AppStore store) => _all[store] ??= ViewMemory();

  /// Ausschnitt und Zoom je Fläche: Storyboard, Beziehungsnetz (Board-ID) und Landkarte (Karten-ID).
  final Map<String, ({Offset pan, double zoom})> canvas = {};

  /// Storyboard zuletzt als Zeitleiste gezeigt.
  bool boardAsTimeline = false;

  // Pinnwand: Suche, Typ und wie weit gescrollt (je Welt und Kategorie)
  String wallQuery = '';
  String? wallType;
  final Map<String, double> wallScroll = {};

  // Kalender
  DateTime? month, day;

  // Lexikon
  String lexiconQuery = '';
  String? lexiconEntry;

  // Welt-Zeitleiste
  bool timelineByType = false;

  SettingsGroup settings = SettingsGroup.general;
}
