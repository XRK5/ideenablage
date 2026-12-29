import 'package:flutter/widgets.dart';

import '../store.dart';

/// Merkt sich, wo man in jeder Ansicht war (Suche, Ausschnitt, Zoom, Monat …), solange die App läuft.
/// So steht nach einem Wechsel zwischen den Bereichen alles wieder da, wo man es verlassen hat.
class ViewMemory {
  static final _all = Expando<ViewMemory>();
  static ViewMemory of(AppStore store) => _all[store] ??= ViewMemory();

  /// Ausschnitt und Zoom je Fläche: Storyboard, Beziehungsnetz (Board-ID) und Landkarte (Karten-ID).
  final Map<String, ({Offset pan, double zoom})> canvas = {};

  // Pinnwand
  String boardQuery = '';
  Object? boardFilter;
  double boardScroll = 0;

  // Kalender
  DateTime? month, day;

  // Lexikon
  String lexiconQuery = '';
  String? lexiconEntry;

  // Welt-Zeitleiste
  Object? timelineRows;
  double? timelineScale;
  double timelineX = 0;
}
