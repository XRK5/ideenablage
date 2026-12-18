// Storyboard: Boards mit frei liegenden Karten, farbigen Linien und umrandeten Abschnitten.
// Jedes Board ist eine Datei `boards/<id>.json` und wird als Ganzes abgeglichen (neuere Version gewinnt).

import 'dart:math' as math;
import 'dart:ui';
import 'i18n.dart';

Map<String, dynamic> _unknown(Map<String, dynamic> j, Set<String> known) =>
    {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value};

double _num(dynamic v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;

List<String> _strings(dynamic v) => v is List ? v.whereType<String>().toList() : <String>[];

/// Rastergröße für das Einrasten beim Loslassen.
const boardGrid = 20.0;

double snapToGrid(double v) => (v / boardGrid).roundToDouble() * boardGrid;

/// idea = Idee, note = Notizkarte, branch = Abzweig in ein anderes Board,
/// entry = Einstieg (im Abzweig-Board: woher man kommt), back = Rückkehr-Punkt in ein anderes Board.
enum CardKind { idea, note, branch, entry, back }

/// Karte auf einem Board: eine Idee (verweist auf den Eintrag), eine Notizkarte (nur Text)
/// oder eine Sprungkarte in ein anderes Board ([targetBoardId], bei Rückkehr auch [targetCardId]).
class BoardCard {
  BoardCard({
    required this.id,
    required this.kind,
    this.entryId,
    this.text = '',
    required this.x,
    required this.y,
    this.w,
    this.h,
    this.targetBoardId,
    this.targetCardId,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? {};

  static const ideaSize = Size(200, 112);
  static const noteSize = Size(190, 96);
  static const jumpSize = Size(220, 104);
  static const minSize = Size(140, 72);
  static const maxSize = Size(640, 480);
  static const _known = {'id', 'kind', 'entryId', 'text', 'x', 'y', 'w', 'h', 'targetBoardId', 'targetCardId'};

  final String id;
  CardKind kind;
  String? entryId;
  String text;
  double x, y;

  /// Eigene Größe (null = Standardgröße der Kartenart).
  double? w, h;

  /// Sprungkarten: Ziel-Board und (bei Einstieg/Rückkehr) Ziel-Karte.
  String? targetBoardId;
  String? targetCardId;
  final Map<String, dynamic> extra;

  bool get isJump => kind == CardKind.branch || kind == CardKind.entry || kind == CardKind.back;

  Size get defaultSize => switch (kind) {
        CardKind.note => noteSize,
        CardKind.idea => ideaSize,
        _ => jumpSize,
      };
  Size get size => Size(w ?? defaultSize.width, h ?? defaultSize.height);
  Rect get rect => Offset(x, y) & size;
  Offset get center => rect.center;

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'kind': kind.name,
        if (entryId != null) 'entryId': entryId,
        'text': text,
        'x': x,
        'y': y,
        if (w != null) 'w': w,
        if (h != null) 'h': h,
        if (targetBoardId != null) 'targetBoardId': targetBoardId,
        if (targetCardId != null) 'targetCardId': targetCardId,
      };

  static BoardCard? fromJson(dynamic j) {
    if (j is! Map<String, dynamic> || j['id'] is! String) return null;
    final w = j['w'], h = j['h'];
    return BoardCard(
      id: j['id'] as String,
      kind: CardKind.values.asNameMap()[j['kind']] ?? CardKind.idea,
      entryId: j['entryId'] as String?,
      text: j['text'] as String? ?? '',
      x: _num(j['x']),
      y: _num(j['y']),
      w: w is num ? w.toDouble().clamp(minSize.width, maxSize.width) : null,
      h: h is num ? h.toDouble().clamp(minSize.height, maxSize.height) : null,
      targetBoardId: j['targetBoardId'] as String?,
      targetCardId: j['targetCardId'] as String?,
      extra: _unknown(j, _known),
    );
  }
}

/// Abschnitt: farbig umrandeter Bereich mit Titel. Karten, deren Mitte darin liegt, gehören dazu.
class BoardGroup {
  BoardGroup({
    required this.id,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    String? title,
    required this.color,
    this.collapsed = false,
    Map<String, dynamic>? extra,
  })  : title = title ?? tr('Neuer Abschnitt'),
        extra = extra ?? {};

  /// Größe eines eingeklappten Abschnitts.
  static const pillSize = Size(240, 56);
  static const _known = {'id', 'x', 'y', 'w', 'h', 'title', 'color', 'collapsed'};

  final String id;
  double x, y, w, h;
  String title;
  int color;
  bool collapsed;
  final Map<String, dynamic> extra;

  Rect get rect => Rect.fromLTWH(x, y, w, h);
  Rect get pillRect => Offset(x, y) & pillSize;

  /// Was auf dem Board zu sehen ist.
  Rect get shownRect => collapsed ? pillRect : rect;

  Map<String, dynamic> toJson() =>
      {...extra, 'id': id, 'x': x, 'y': y, 'w': w, 'h': h, 'title': title, 'color': color, 'collapsed': collapsed};

  static BoardGroup? fromJson(dynamic j) {
    if (j is! Map<String, dynamic> || j['id'] is! String) return null;
    return BoardGroup(
      id: j['id'] as String,
      x: _num(j['x']),
      y: _num(j['y']),
      w: math.max(160, _num(j['w'], 400)),
      h: math.max(120, _num(j['h'], 300)),
      title: j['title'] as String? ?? '',
      color: j['color'] as int? ?? 0xFF4F46E5,
      collapsed: j['collapsed'] as bool? ?? false,
      extra: _unknown(j, _known),
    );
  }
}

enum LineStyle { solid, dashed, dotted }

extension LineStyleLabel on LineStyle {
  String get label => switch (this) {
        LineStyle.solid => tr('Linie'),
        LineStyle.dashed => tr('Gestrichelt'),
        LineStyle.dotted => tr('Gepunktet'),
      };
}

/// Verbindungslinie zwischen zwei Karten oder (ab 1.16.0) Abschnitten.
class BoardLine {
  BoardLine({
    required this.id,
    required this.from,
    required this.to,
    required this.color,
    this.label = '',
    this.arrow = true,
    this.style = LineStyle.solid,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? {};

  static const _known = {'id', 'from', 'to', 'color', 'label', 'arrow', 'style'};

  final String id;
  final String from, to;
  int color;
  String label;
  bool arrow;
  LineStyle style;
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() =>
      {...extra, 'id': id, 'from': from, 'to': to, 'color': color, 'label': label, 'arrow': arrow, 'style': style.name};

  static BoardLine? fromJson(dynamic j) {
    if (j is! Map<String, dynamic> || j['id'] is! String || j['from'] is! String || j['to'] is! String) return null;
    return BoardLine(
      id: j['id'] as String,
      from: j['from'] as String,
      to: j['to'] as String,
      color: j['color'] as int? ?? 0xFF4F46E5,
      label: j['label'] as String? ?? '',
      arrow: j['arrow'] as bool? ?? true,
      style: LineStyle.values.asNameMap()[j['style']] ?? LineStyle.solid,
      extra: _unknown(j, _known),
    );
  }
}

class Board {
  Board({
    required this.id,
    required this.name,
    this.order = 0,
    DateTime? updatedAt,
    this.deleted = false,
    List<String>? strands,
    List<String>? hiddenTracks,
    List<BoardCard>? cards,
    List<BoardGroup>? groups,
    List<BoardLine>? lines,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        strands = strands ?? [],
        hiddenTracks = hiddenTracks ?? [],
        cards = cards ?? [],
        groups = groups ?? [],
        lines = lines ?? [],
        extra = extra ?? {};

  static const _known = {'id', 'name', 'order', 'updatedAt', 'deleted', 'strands', 'hiddenTracks', 'cards', 'groups', 'lines'};

  final String id;
  String name;
  int order;
  DateTime updatedAt;
  bool deleted;

  /// Tags, die in der Zeitleiste als Handlungsstrang (Zeile) erscheinen, in dieser Reihenfolge.
  List<String> strands;

  /// Zeitleiste: ausgeblendete Abzweig-Spuren (IDs der Abzweig-Boards).
  List<String> hiddenTracks;
  List<BoardCard> cards;
  List<BoardGroup> groups;
  List<BoardLine> lines;
  final Map<String, dynamic> extra;

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'name': name,
        'order': order,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
        'strands': strands,
        if (hiddenTracks.isNotEmpty) 'hiddenTracks': hiddenTracks,
        'cards': [for (final c in cards) c.toJson()],
        'groups': [for (final g in groups) g.toJson()],
        'lines': [for (final l in lines) l.toJson()],
      };

  factory Board.fromJson(Map<String, dynamic> j) => Board(
        id: j['id'] as String,
        name: j['name'] as String? ?? tr('Board'),
        order: j['order'] as int? ?? 0,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        deleted: j['deleted'] as bool? ?? false,
        strands: _strings(j['strands']),
        hiddenTracks: _strings(j['hiddenTracks']),
        cards: [if (j['cards'] is List) for (final c in j['cards'] as List) ?BoardCard.fromJson(c)],
        groups: [if (j['groups'] is List) for (final g in j['groups'] as List) ?BoardGroup.fromJson(g)],
        lines: [if (j['lines'] is List) for (final l in j['lines'] as List) ?BoardLine.fromJson(l)],
        extra: _unknown(j, _known),
      );

  /// Zählt hoch, wenn das Board von außen ersetzt wurde (Abgleich zusammengeführt): Der
  /// Rückgängig-Verlauf beginnt dann neu.
  int revision = 0;

  /// Übernimmt den Inhalt von [n] (gleiche ID) in dieses Objekt, damit offene Ansichten weiter
  /// mit demselben Board arbeiten.
  void assignFrom(Board n) {
    name = n.name;
    order = n.order;
    updatedAt = n.updatedAt;
    deleted = n.deleted;
    strands = n.strands;
    hiddenTracks = n.hiddenTracks;
    cards = n.cards;
    groups = n.groups;
    lines = n.lines;
    extra
      ..clear()
      ..addAll(n.extra);
    revision++;
  }

  BoardCard? card(String id) => cards.where((c) => c.id == id).firstOrNull;
  BoardGroup? group(String id) => groups.where((g) => g.id == id).firstOrNull;

  /// Abschnitt, in dem die Mitte der Karte liegt (bei überlappenden der oberste).
  BoardGroup? groupAt(BoardCard c, {Offset? at}) {
    final p = at ?? c.center;
    BoardGroup? found;
    for (final g in groups) {
      if (g.rect.contains(p)) found = g;
    }
    return found;
  }

  List<BoardCard> membersOf(BoardGroup g) => cards.where((c) => groupAt(c)?.id == g.id).toList();

  /// Wo eine Karte gezeichnet bzw. angeschlossen wird: in einem eingeklappten Abschnitt dessen Kurzform.
  Rect visibleRect(BoardCard c) {
    final g = groupAt(c);
    return g != null && g.collapsed ? g.pillRect : c.rect;
  }

  bool isHidden(BoardCard c) => groupAt(c)?.collapsed ?? false;

  /// Wo eine Linie an [id] anschließt: Karte (sichtbare Fläche) oder Abschnitt (ab 1.16.0).
  Rect? endpointRect(String id) {
    final c = card(id);
    if (c != null) return visibleRect(c);
    return group(id)?.shownRect;
  }

  /// Linien von Abschnitt zu Abschnitt (bestimmen die Reihenfolge in der Zeitleiste).
  Iterable<BoardLine> get sectionLines => lines.where((l) => l.from != l.to && group(l.from) != null && group(l.to) != null);

  /// Ideen, die im selben Abschnitt liegen wie eine Karte der Idee [entryId] (ohne sie selbst).
  /// Ergebnis: Abschnitt → IDs der anderen Ideen.
  Map<BoardGroup, List<String>> sameSection(String entryId) {
    final out = <BoardGroup, List<String>>{};
    for (final c in cards) {
      if (c.kind != CardKind.idea || c.entryId != entryId) continue;
      final g = groupAt(c);
      if (g == null || out.containsKey(g)) continue;
      final others = <String>[];
      for (final o in cards) {
        final id = o.entryId;
        if (o.kind != CardKind.idea || id == null || id == entryId || others.contains(id)) continue;
        if (groupAt(o)?.id == g.id) others.add(id);
      }
      if (others.isNotEmpty) out[g] = others;
    }
    return out;
  }
}

/// Punkt auf dem Rand von [r] in Richtung [target] (plus kleiner Abstand), für Linienenden.
Offset edgePoint(Rect r, Offset target, {double gap = 4}) {
  final c = r.center;
  final d = target - c;
  final tx = (r.width / 2 + gap) / math.max(d.dx.abs(), 0.01);
  final ty = (r.height / 2 + gap) / math.max(d.dy.abs(), 0.01);
  final t = math.min(tx, ty);
  return c + d * t;
}

/// Abstand eines Punkts von einer Strecke (zum Antippen von Linien).
double distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (len2 == 0) return (p - a).distance;
  final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

/// Wie weit eine Karte zurückgehalten wird, wenn sie aus ihrem Abschnitt gezogen wird.
/// Gibt die erlaubte Mitte zurück und ob sie sich losgerissen hat.
({Offset center, bool released}) resistInGroup(Rect group, Size card, Offset wanted, {double breakAway = 90, double pad = 12}) {
  final lx = group.left + pad + card.width / 2;
  final hx = math.max(lx, group.right - pad - card.width / 2);
  final ly = group.top + pad + card.height / 2;
  final hy = math.max(ly, group.bottom - pad - card.height / 2);
  final clamped = Offset(wanted.dx.clamp(lx, hx), wanted.dy.clamp(ly, hy));
  final over = (wanted - clamped).distance;
  if (over > breakAway) return (center: wanted, released: true);
  return (center: clamped, released: false);
}

// ---- Angleichen ----
/// Ordnet [cards] in einem Raster an. Ohne [area]: alle in der häufigsten Größe, Reihenfolge zeilenweise
/// wie bisher, so viele Spalten wie die breiteste bisherige Zeile. Mit [area] (Abschnitt): alle Karten
/// bekommen dieselbe Größe und füllen den Abschnitt gleichmäßig ([fillArea]); [area] im Ergebnis = neue Größe.
({Map<String, Rect> cards, Rect? area}) arrangeCards(List<BoardCard> cards, {Rect? area, double gap = boardGrid}) {
  final counts = <Size, int>{};
  for (final c in cards) {
    counts[c.size] = (counts[c.size] ?? 0) + 1;
  }
  final size = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  // Zeilen erkennen: Karten, deren Mitte höchstens eine halbe Kartenhöhe auseinander liegt.
  final byY = [...cards]..sort((a, b) => a.center.dy.compareTo(b.center.dy));
  final rows = <List<BoardCard>>[];
  for (final c in byY) {
    final row = rows.lastOrNull;
    if (row != null && (c.center.dy - row.first.center.dy).abs() <= size.height / 2) {
      row.add(c);
    } else {
      rows.add([c]);
    }
  }
  for (final r in rows) {
    r.sort((a, b) => a.center.dx.compareTo(b.center.dx));
  }
  final ordered = [for (final r in rows) ...r];
  if (area != null) {
    final f = fillArea(ordered.map((c) => c.id).toList(), area);
    return (cards: f.cards, area: f.area);
  }
  final cols = rows.map((r) => r.length).reduce(math.max);
  final left = snapToGrid(cards.map((c) => c.x).reduce(math.min));
  final top = snapToGrid(cards.map((c) => c.y).reduce(math.min));
  final out = <String, Rect>{};
  for (final (i, c) in ordered.indexed) {
    final x = left + (i % cols) * (size.width + gap);
    final y = top + (i ~/ cols) * (size.height + gap);
    out[c.id] = Rect.fromLTWH(x, y, size.width, size.height);
  }
  return (cards: out, area: null);
}

/// Seitenverhältnis (Breite : Höhe), in dem Karten beim Füllen eines Abschnitts bleiben.
const _minRatio = 1.2, _maxRatio = 2.6;

/// Abstand zwischen den Karten und zum Rand, wenn ein Abschnitt gefüllt wird.
const fillGap = boardGrid * 1.5;

/// Füllt [area] mit den Karten [ids] (in dieser Reihenfolge, zeilenweise): alle gleich groß, so groß,
/// dass sie den Abschnitt möglichst gleichmäßig ausfüllen. Werden die Karten dabei zu klein, zu groß
/// oder zu lang gezogen, wächst bzw. schrumpft der Abschnitt (linke obere Ecke bleibt).
({Map<String, Rect> cards, Rect area}) fillArea(List<String> ids, Rect area, {double gap = fillGap}) {
  final n = ids.length;
  const pad = boardGrid * 2;
  final inner = area.deflate(pad);
  const minS = BoardCard.minSize, maxS = BoardCard.maxSize;
  ({int cols, int rows, double w, double h, double score})? best;
  for (var cols = 1; cols <= n; cols++) {
    final rows = (n / cols).ceil();
    if ((rows - 1) * cols >= n) continue; // Spaltenzahl ergibt leere Zeile
    var w = ((inner.width - (cols - 1) * gap) / cols).clamp(minS.width, maxS.width);
    var h = ((inner.height - (rows - 1) * gap) / rows).clamp(minS.height, maxS.height);
    if (w / h > _maxRatio) w = math.max(minS.width, h * _maxRatio);
    if (w / h < _minRatio) h = math.max(minS.height, w / _minRatio);
    w = math.max(minS.width, (w / 10).floorToDouble() * 10);
    h = math.max(minS.height, (h / 10).floorToDouble() * 10);
    final needW = cols * w + (cols - 1) * gap, needH = rows * h + (rows - 1) * gap;
    // Anteil der (ggf. gewachsenen) Fläche, den die Karten bedecken, je mehr, desto besser; und muss
    // der Abschnitt wachsen, dann möglichst wenig (sonst würde er z. B. zu einer langen Zeile).
    final big = math.max(inner.width, needW) * math.max(inner.height, needH);
    final score = n * w * h / big * (inner.width * inner.height / big);
    if (best == null || score > best.score + 1e-9) best = (cols: cols, rows: rows, w: w, h: h, score: score);
  }
  final b = best!;
  final needW = b.cols * b.w + (b.cols - 1) * gap, needH = b.rows * b.h + (b.rows - 1) * gap;
  // Abschnitt passt sich den Karten an (aufs Raster gerundet, nie kleiner als nötig).
  double up(double v) => (v / boardGrid).ceilToDouble() * boardGrid;
  final newArea = Rect.fromLTWH(area.left, area.top, up(needW + 2 * pad), up(needH + 2 * pad));
  final box = newArea.deflate(pad);
  // Rest vom Aufrunden gleichmäßig verteilen: Karten mittig im Abschnitt.
  final left = box.left + (box.width - needW) / 2, top = box.top + (box.height - needH) / 2;
  final out = <String, Rect>{};
  for (final (i, id) in ids.indexed) {
    final col = i % b.cols, row = i ~/ b.cols;
    // Letzte, nicht volle Zeile mittig unter den anderen.
    final inRow = row == b.rows - 1 ? n - row * b.cols : b.cols;
    final shift = (b.cols - inRow) * (b.w + gap) / 2;
    final x = left + shift + col * (b.w + gap);
    final y = top + row * (b.h + gap);
    out[id] = Rect.fromLTWH(x.roundToDouble(), y.roundToDouble(), b.w, b.h);
  }
  return (cards: out, area: newArea);
}

// ---- Freie Stellen ----
/// Freie Stelle für ein neues Element der Größe [size], möglichst nah an [near] (Mitte): überdeckt keine
/// der Flächen [taken] (Karten, Abschnitte) und hält [margin] Abstand. Ergebnis = linke obere Ecke auf dem Raster.
Offset freeSpot(Size size, Offset near, Iterable<Rect> taken, {double margin = boardGrid * 2}) {
  final blocked = [for (final r in taken) r.inflate(margin)];
  Offset at(Offset c) => Offset(snapToGrid(c.dx - size.width / 2), snapToGrid(c.dy - size.height / 2));
  bool free(Offset tl) => !blocked.any((r) => r.overlaps(tl & size));
  const step = boardGrid * 2;
  for (var ring = 0; ring <= 200; ring++) {
    Offset? found;
    var bestD = double.infinity;
    void check(int i, int j) {
      final tl = at(near + Offset(i * step, j * step));
      if (!free(tl)) return;
      final d = ((tl & size).center - near).distanceSquared;
      if (d < bestD) {
        bestD = d;
        found = tl;
      }
    }

    if (ring == 0) {
      check(0, 0);
    } else {
      for (var k = -ring; k <= ring; k++) {
        check(k, -ring);
        check(k, ring);
        if (k != -ring && k != ring) {
          check(-ring, k);
          check(ring, k);
        }
      }
    }
    if (found != null) return found!;
  }
  // Notfall: unter allem anderen.
  final bottom = blocked.isEmpty ? near.dy : blocked.map((r) => r.bottom).reduce(math.max);
  return Offset(snapToGrid(near.dx - size.width / 2), snapToGrid(bottom + margin));
}

/// Karte [card] wurde im Abschnitt [area] losgelassen, in dem schon [others] liegen. Sind die anderen
/// gleich groß, bekommt sie deren Größe und rutscht auf den nächsten freien Platz in ihrem Raster;
/// sonst nur auf eine freie Stelle im Abschnitt. Ist kein Platz frei, wächst der Abschnitt nach unten.
({Rect card, Rect area}) slotInSection(BoardCard card, Rect area, List<BoardCard> others) {
  const pad = boardGrid;
  final inner = area.deflate(pad);
  final sizes = others.map((c) => c.size).toSet();
  final size = sizes.length == 1 ? sizes.first : card.size;
  final want = Offset(card.x, card.y);
  bool clear(Rect r) => !others.any((o) => o.rect.deflate(1).overlaps(r));
  if (others.isEmpty || sizes.length != 1) {
    // Kein gemeinsames Raster: nur in den Abschnitt holen und Überdeckungen vermeiden.
    final r0 = Offset(
          snapToGrid(want.dx.clamp(inner.left, math.max(inner.left, inner.right - size.width))),
          snapToGrid(want.dy.clamp(inner.top, math.max(inner.top, inner.bottom - size.height))),
        ) &
        size;
    if (clear(r0)) return (card: r0, area: area);
    final tl = freeSpot(size, r0.center, others.map((o) => o.rect), margin: boardGrid / 2);
    final r = tl & size;
    return (card: r, area: area.expandToInclude(r.inflate(pad)));
  }
  // Raster der anderen: ihre Spalten und Zeilen, nach beiden Seiten fortgesetzt.
  double stepOf(Iterable<double> vs, double len) {
    final s = vs.toSet().toList()..sort();
    var step = double.infinity;
    for (var i = 1; i < s.length; i++) {
      final d = s[i] - s[i - 1];
      if (d >= len * .9 && d < step) step = d;
    }
    return step.isFinite ? step : len + fillGap;
  }

  final sx = stepOf(others.map((o) => o.x), size.width), sy = stepOf(others.map((o) => o.y), size.height);
  List<double> line(Iterable<double> vs, double step, double lo, double hi, double len) {
    final out = vs.toSet();
    final base = vs.reduce(math.min);
    for (var v = base - step; v >= lo - .5; v -= step) {
      out.add(v);
    }
    for (var v = vs.reduce(math.max) + step; v + len <= hi + .5; v += step) {
      out.add(v);
    }
    return out.toList();
  }

  final xs = line(others.map((o) => o.x), sx, inner.left, inner.right, size.width);
  final ys = line(others.map((o) => o.y), sy, inner.top, inner.bottom, size.height);
  Rect? bestR;
  var bestD = double.infinity;
  for (final x in xs) {
    for (final y in ys) {
      final r = Offset(x, y) & size;
      if (r.right > area.right + .5 || r.bottom > area.bottom + .5 || r.left < area.left - .5 || r.top < area.top - .5) continue;
      if (!clear(r)) continue;
      final d = (Offset(x, y) - want).distanceSquared;
      if (d < bestD) {
        bestD = d;
        bestR = r;
      }
    }
  }
  if (bestR != null) return (card: bestR, area: area);
  // Kein Platz: neue Zeile unter den anderen, in der Spalte, die am nächsten liegt.
  final y = others.map((o) => o.y).reduce(math.max) + sy;
  final x = xs.reduce((a, b) => (a - want.dx).abs() <= (b - want.dx).abs() ? a : b);
  final r = Offset(x, y) & size;
  final grown = Rect.fromLTRB(area.left, area.top, area.right, math.max(area.bottom, ((r.bottom + boardGrid * 2) / boardGrid).ceilToDouble() * boardGrid));
  return (card: r, area: grown);
}

// ---- Vorlagen ----
enum BoardTemplate { empty, threeActs, heroJourney }

extension BoardTemplateInfo on BoardTemplate {
  String get label => switch (this) {
        BoardTemplate.empty => tr('Leer'),
        BoardTemplate.threeActs => tr('Drei Akte'),
        BoardTemplate.heroJourney => tr('Heldenreise'),
      };
  String get description => switch (this) {
        BoardTemplate.empty => tr('Freie Fläche ohne Abschnitte.'),
        BoardTemplate.threeActs => tr('Anfang, Konfrontation, Auflösung.'),
        BoardTemplate.heroJourney => tr('Die zwölf Stationen nach Vogler, in vier Farben.'),
      };
}

final heroStations = [
  tr('Gewohnte Welt'), tr('Ruf des Abenteuers'), tr('Weigerung'), tr('Mentor'), tr('Über die Schwelle'), tr('Proben, Verbündete, Feinde'),
  tr('Vordringen zur Höhle'), tr('Entscheidende Prüfung'), tr('Belohnung'), tr('Rückweg'), tr('Auferstehung'), tr('Rückkehr mit dem Elixier'),
];

/// Abschnitte einer Vorlage. [colors] ist die Kategorie-Palette, [newId] erzeugt IDs.
List<BoardGroup> templateGroups(BoardTemplate t, List<int> colors, String Function() newId) {
  switch (t) {
    case BoardTemplate.empty:
      return [];
    case BoardTemplate.threeActs:
      final acts = [(tr('Akt 1: Anfang'), 0), (tr('Akt 2: Konfrontation'), 2), (tr('Akt 3: Auflösung'), 7)];
      return [
        for (final (i, (title, c)) in acts.indexed)
          BoardGroup(id: newId(), x: 40 + i * 480.0, y: 60, w: 440, h: 520, title: title, color: colors[c % colors.length]),
      ];
    case BoardTemplate.heroJourney:
      const quarter = [0, 2, 7, 6];
      return [
        for (final (i, title) in heroStations.indexed)
          BoardGroup(
            id: newId(),
            x: 40 + (i % 4) * 340.0,
            y: 60 + (i ~/ 4) * 280.0,
            w: 300,
            h: 240,
            title: '${i + 1}. $title',
            color: colors[quarter[i ~/ 3] % colors.length],
          ),
      ];
  }
}

// ---- Zeitleiste ----
/// Eine Spalte der Zeitleiste: Abschnitte, die übereinander liegen, gehören in dieselbe Spalte
/// (z. B. ein Nebenabschnitt unter „Akt 3“). Leer = Karten ohne Abschnitt.
class TimelineColumn {
  TimelineColumn(this.groups);

  /// Von oben nach unten.
  final List<BoardGroup> groups;
  BoardGroup? get main => groups.firstOrNull;
}

/// Eine Spur (Zeile) der Zeitleiste: ein Handlungsstrang (Tag), „Weitere“ oder ein Abzweig-Board.
class TimelineRow {
  TimelineRow({this.tag, this.board, this.from});

  /// Handlungsstrang; null bei „Weitere“ und Abzweig-Spuren.
  final String? tag;

  /// Abzweig-Spur: das Board, in das abgezweigt wird.
  final Board? board;

  /// Karte (in diesem Board), von der die Spur abzweigt, falls erkennbar.
  BoardCard? from;

  bool get isBranch => board != null;
  bool get isRest => tag == null && board == null;
}

/// Ein Feld der Zeitleiste. Bei Abzweig-Spuren auch der Hinweis, wo es zurückgeht.
class TimelineCell {
  final List<BoardCard> cards = [];

  /// Abzweig-Spur: Karten im Abzweig-Board außer den gezeigten.
  int more = 0;

  /// Abzweig-Spur: hier kommt die Route zurück (Zielkarte der Rückkehr).
  BoardCard? returnsTo;
}

class Timeline {
  Timeline(this.columns, this.rows, this.cells);
  final List<TimelineColumn> columns;
  final List<TimelineRow> rows;

  /// cells[row][column]
  final List<List<TimelineCell>> cells;
}

/// Spalten aus den Abschnitten: von links nach rechts; was sich waagerecht mit einer Spalte
/// überschneidet (Mitte liegt darin), kommt in dieselbe Spalte.
/// Gibt es Pfeile von Abschnitt zu Abschnitt, bestimmen sie die Reihenfolge: dann ist jeder Abschnitt
/// eine eigene Spalte, und ein Abschnitt kommt direkt nach dem, von dem sein Pfeil ausgeht.
List<TimelineColumn> timelineColumns(Board b) {
  final sorted = [...b.groups]..sort((a, c) => a.x.compareTo(c.x));
  final cols = <(double, double, List<BoardGroup>)>[];
  for (final g in sorted) {
    final mid = g.x + g.w / 2;
    final last = cols.lastOrNull;
    if (last != null && mid >= last.$1 && mid <= last.$2) {
      last.$3.add(g);
      cols[cols.length - 1] = (last.$1, math.max(last.$2, g.x + g.w), last.$3);
    } else {
      cols.add((g.x, g.x + g.w, [g]));
    }
  }
  final byPosition = [
    for (final c in cols) TimelineColumn(c.$3..sort((a, x) => a.y.compareTo(x.y))),
  ];
  final arrows = b.sectionLines.toList();
  if (arrows.isEmpty) return byPosition;
  // Rangfolge nach Lage (wie ohne Pfeile), für Abschnitte ohne Pfeil und bei Gleichstand.
  final rank = <String, int>{};
  for (final col in byPosition) {
    for (final g in col.groups) {
      rank[g.id] = rank.length;
    }
  }
  final next = <String, List<String>>{};
  final incoming = <String, int>{for (final g in b.groups) g.id: 0};
  for (final l in arrows) {
    (next[l.from] ??= []).add(l.to);
    incoming[l.to] = incoming[l.to]! + 1;
  }
  final order = <BoardGroup>[];
  final left = {for (final g in b.groups) g.id: g};
  int byRank(BoardGroup a, BoardGroup c) => rank[a.id]!.compareTo(rank[c.id]!);
  String? last;
  while (left.isNotEmpty) {
    // Am liebsten der Abschnitt, auf den der zuletzt gesetzte zeigt; sonst der erste freie nach Lage.
    final ready = left.values.where((g) => incoming[g.id] == 0).toList()..sort(byRank);
    final follow = last == null ? <BoardGroup>[] : ready.where((g) => next[last]?.contains(g.id) ?? false).toList();
    // Kreis (A → B → A): den vordersten nehmen, damit es weitergeht.
    final pick = follow.firstOrNull ?? ready.firstOrNull ?? (left.values.toList()..sort(byRank)).first;
    order.add(pick);
    left.remove(pick.id);
    for (final n in next[pick.id] ?? const <String>[]) {
      if (left.containsKey(n)) incoming[n] = incoming[n]! - 1;
    }
    last = pick.id;
  }
  return [for (final g in order) TimelineColumn([g])];
}

/// Zeitleiste eines Boards. Spalten: siehe [timelineColumns] (plus „Ohne Abschnitt“).
/// Spuren: jeder als Handlungsstrang markierte Tag (eine Karte mit zwei Strang-Tags steht in
/// beiden), „Weitere“ für Karten ohne Strang und je Abzweig ein eigenes Board.
/// [usedTags]: nur Stränge, die noch benutzt werden. [boardOf]: andere Boards (für Abzweige).
Timeline buildTimeline(Board b, List<String> Function(BoardCard c) tagsOf,
    {Set<String>? usedTags, Board? Function(String id)? boardOf}) {
  final cols = timelineColumns(b);
  final loose = b.cards.where((c) => b.groupAt(c) == null).toList();
  final hasLoose = loose.isNotEmpty || cols.isEmpty;
  int colOf(BoardCard c) {
    final g = b.groupAt(c);
    if (g == null) return hasLoose ? cols.length : -1;
    return cols.indexWhere((col) => col.groups.any((x) => x.id == g.id));
  }

  final strands = b.strands.where((t) => usedTags == null || usedTags.contains(t)).toList();
  final rows = <TimelineRow>[for (final t in strands) TimelineRow(tag: t), TimelineRow()];
  final branches = <(BoardCard, Board)>[];
  if (boardOf != null) {
    for (final c in b.cards) {
      if (c.kind != CardKind.branch || c.targetBoardId == null) continue;
      final tb = boardOf(c.targetBoardId!);
      if (tb == null || tb.deleted || b.hiddenTracks.contains(tb.id)) continue;
      branches.add((c, tb));
      rows.add(TimelineRow(board: tb));
    }
  }
  final nCols = cols.length + (hasLoose ? 1 : 0);
  final cells = [for (final _ in rows) [for (var i = 0; i < nCols; i++) TimelineCell()]];
  final story = b.cards.where((c) => !c.isJump).toList()
    ..sort((a, c) => a.y != c.y ? a.y.compareTo(c.y) : a.x.compareTo(c.x));
  for (final c in story) {
    final ci = colOf(c);
    if (ci < 0) continue;
    final tags = tagsOf(c);
    var placed = false;
    for (final (ri, t) in strands.indexed) {
      if (tags.contains(t)) {
        cells[ri][ci].cards.add(c);
        placed = true;
      }
    }
    if (!placed) cells[strands.length][ci].cards.add(c);
  }
  // Abzweige: Karten des Abzweig-Boards in der Spalte des Abzweigs, Rückkehr in der Spalte des Ziels.
  for (final (i, (card, tb)) in branches.indexed) {
    final ri = strands.length + 1 + i;
    final row = rows[ri];
    row.from = b.lines.where((l) => l.to == card.id).map((l) => b.card(l.from)).whereType<BoardCard>().firstOrNull;
    final ci = colOf(card);
    final inner = tb.cards.where((c) => !c.isJump).toList()
      ..sort((a, c) => a.x != c.x ? a.x.compareTo(c.x) : a.y.compareTo(c.y));
    if (ci >= 0) {
      cells[ri][ci].cards.addAll(inner.take(1));
      cells[ri][ci].more = math.max(0, inner.length - 1);
    }
    for (final back in tb.cards.where((c) => c.kind == CardKind.back && c.targetBoardId == b.id)) {
      final target = back.targetCardId == null ? null : b.card(back.targetCardId!);
      if (target == null) continue;
      final ti = colOf(target);
      if (ti >= 0) cells[ri][ti].returnsTo = target;
    }
  }
  // Wo zweigt ein Strang ab? Erste Karte der Spur, die eine Linie von einer Karte außerhalb bekommt.
  for (final (ri, row) in rows.indexed) {
    if (row.isBranch || row.isRest) continue;
    final members = {for (final cell in cells[ri]) ...cell.cards.map((c) => c.id)};
    for (final cell in cells[ri]) {
      for (final c in cell.cards) {
        final src = b.lines.where((l) => l.to == c.id && !members.contains(l.from)).map((l) => b.card(l.from)).firstOrNull;
        if (src != null && !src.isJump) {
          row.from = src;
          break;
        }
      }
      if (row.from != null || cell.cards.isNotEmpty) break;
    }
  }
  // „Weitere“ weglassen, wenn es Stränge gibt und dort nichts liegt.
  final restIndex = strands.length;
  if (strands.isNotEmpty && cells[restIndex].every((c) => c.cards.isEmpty)) {
    rows.removeAt(restIndex);
    cells.removeAt(restIndex);
  }
  return Timeline([...cols, if (hasLoose) TimelineColumn([])], rows, cells);
}
