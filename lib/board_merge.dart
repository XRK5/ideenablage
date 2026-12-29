import 'dart:convert';

import 'map_doc.dart' show WorldMap;

/// Führt zwei Fassungen eines Storyboards zusammen ([mine] und [theirs], z. B. dieses Gerät und
/// Dropbox), ausgehend vom letzten gemeinsamen Stand [base].
///
/// Karten, Abschnitte und Pfeile werden einzeln verglichen:
/// - neu auf einer Seite: kommt dazu,
/// - nur auf einer Seite geändert: diese Änderung gilt,
/// - auf einer Seite gelöscht, auf der anderen unverändert: bleibt gelöscht,
/// - auf beiden Seiten geändert: die Seite mit dem neueren `updatedAt` gewinnt (nur für dieses Teil),
/// - auf einer Seite gelöscht, auf der anderen geändert: die Änderung bleibt erhalten.
/// Ohne [base] (unbekannt) wird nichts gelöscht: Es gilt die Vereinigung beider Seiten.
/// Die übrigen Felder (Name, Stränge …) werden genauso einzeln behandelt.
Map<String, dynamic> mergeBoardJson(
  Map<String, dynamic>? base,
  Map<String, dynamic> mine,
  Map<String, dynamic> theirs,
) {
  final out = _mergeJson(base, mine, theirs, _lists);
  // Pfeile, deren Anfang oder Ende es nicht mehr gibt, fallen weg.
  final ids = <String>{
    for (final c in _items(out['cards'])) c['id'] as String,
    for (final g in _items(out['groups'])) g['id'] as String,
  };
  out['lines'] = [
    for (final l in _items(out['lines']))
      if (ids.contains(l['from']) && ids.contains(l['to'])) l,
  ];
  return out;
}

/// Dasselbe für Landkarten: Pins, Stempel, Linien, Reiche und Schrift werden einzeln verglichen.
Map<String, dynamic> mergeMapJson(
  Map<String, dynamic>? base,
  Map<String, dynamic> mine,
  Map<String, dynamic> theirs,
) => _mergeJson(base, mine, theirs, WorldMap.itemLists);

Map<String, dynamic> _mergeJson(
  Map<String, dynamic>? base,
  Map<String, dynamic> mine,
  Map<String, dynamic> theirs,
  Set<String> lists,
) {
  final mu = DateTime.tryParse(mine['updatedAt'] as String? ?? '');
  final tu = DateTime.tryParse(theirs['updatedAt'] as String? ?? '');
  final mineNewer = mu == null || tu == null || !mu.isBefore(tu);
  final b = base ?? const <String, dynamic>{};

  final out = <String, dynamic>{};
  final keys = <String>{...mine.keys, ...theirs.keys, ...b.keys}..remove('updatedAt');
  for (final k in keys) {
    if (lists.contains(k)) {
      out[k] = _mergeList(base == null ? null : _items(b[k]), _items(mine[k]), _items(theirs[k]), mineNewer);
      continue;
    }
    final v = _pick(
      b.containsKey(k),
      b[k],
      mine.containsKey(k),
      mine[k],
      theirs.containsKey(k),
      theirs[k],
      mineNewer,
      hasBase: base != null,
    );
    if (v != _absent) out[k] = v;
  }
  final newest = [mu, tu].whereType<DateTime>().fold<DateTime?>(null, (a, d) => a == null || d.isAfter(a) ? d : a);
  out['updatedAt'] = (newest ?? DateTime.now()).toUtc().toIso8601String();
  return out;
}

const _lists = {'cards', 'groups', 'lines'};
const _absent = Object();

List<Map<String, dynamic>> _items(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map && e['id'] is String) Map<String, dynamic>.from(e),
];

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

/// Wert eines einzelnen Felds bzw. Teils; [_absent] heißt „gibt es nicht (mehr)“.
Object? _pick(
  bool inBase,
  Object? bv,
  bool inMine,
  Object? mv,
  bool inTheirs,
  Object? tv,
  bool mineNewer, {
  required bool hasBase,
}) {
  if (inMine && inTheirs) {
    if (_same(mv, tv)) return mv;
    if (hasBase && inBase && _same(mv, bv)) return tv;
    if (hasBase && inBase && _same(tv, bv)) return mv;
    return mineNewer ? mv : tv;
  }
  if (inMine) {
    // Auf der anderen Seite gelöscht: nur weg, wenn hier unverändert.
    if (hasBase && inBase && _same(mv, bv)) return _absent;
    return mv;
  }
  if (inTheirs) {
    if (hasBase && inBase && _same(tv, bv)) return _absent;
    return tv;
  }
  return _absent;
}

List<Map<String, dynamic>> _mergeList(
  List<Map<String, dynamic>>? base,
  List<Map<String, dynamic>> mine,
  List<Map<String, dynamic>> theirs,
  bool mineNewer,
) {
  final bm = {for (final e in base ?? const <Map<String, dynamic>>[]) e['id'] as String: e};
  final mm = {for (final e in mine) e['id'] as String: e};
  final tm = {for (final e in theirs) e['id'] as String: e};
  // Reihenfolge (= Stapelung): die der neueren Seite, Teile nur von der anderen Seite dahinter.
  final first = mineNewer ? mine : theirs;
  final second = mineNewer ? theirs : mine;
  final order = <String>[
    for (final e in first) e['id'] as String,
    for (final e in second)
      if (!(mineNewer ? mm : tm).containsKey(e['id'])) e['id'] as String,
  ];
  final out = <Map<String, dynamic>>[];
  for (final id in order) {
    final v = _pick(
      bm.containsKey(id),
      bm[id],
      mm.containsKey(id),
      mm[id],
      tm.containsKey(id),
      tm[id],
      mineNewer,
      hasBase: base != null,
    );
    if (v != _absent) out.add(v! as Map<String, dynamic>);
  }
  return out;
}
