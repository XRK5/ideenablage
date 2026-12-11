// Storyboard: Boards mit frei liegenden Karten, farbigen Linien und umrandeten Abschnitten.
// Jedes Board ist eine Datei `boards/<id>.json` und wird als Ganzes abgeglichen (neuere Version gewinnt).

import 'dart:math' as math;
import 'dart:ui';

Map<String, dynamic> _unknown(Map<String, dynamic> j, Set<String> known) =>
    {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value};

double _num(dynamic v, [double fallback = 0]) => v is num ? v.toDouble() : fallback;

List<String> _strings(dynamic v) => v is List ? v.whereType<String>().toList() : <String>[];

/// Rastergröße für das Einrasten beim Loslassen.
const boardGrid = 20.0;

double snapToGrid(double v) => (v / boardGrid).roundToDouble() * boardGrid;

enum CardKind { idea, note }

/// Karte auf einem Board: eine Idee (verweist auf den Eintrag) oder eine Notizkarte (nur Text).
class BoardCard {
  BoardCard({required this.id, required this.kind, this.entryId, this.text = '', required this.x, required this.y, Map<String, dynamic>? extra})
      : extra = extra ?? {};

  static const ideaSize = Size(200, 112);
  static const noteSize = Size(190, 96);
  static const _known = {'id', 'kind', 'entryId', 'text', 'x', 'y'};

  final String id;
  CardKind kind;
  String? entryId;
  String text;
  double x, y;
  final Map<String, dynamic> extra;

  Size get size => kind == CardKind.note ? noteSize : ideaSize;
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
      };

  static BoardCard? fromJson(dynamic j) {
    if (j is! Map<String, dynamic> || j['id'] is! String) return null;
    return BoardCard(
      id: j['id'] as String,
      kind: j['kind'] == 'note' ? CardKind.note : CardKind.idea,
      entryId: j['entryId'] as String?,
      text: j['text'] as String? ?? '',
      x: _num(j['x']),
      y: _num(j['y']),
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
    this.title = 'Neuer Abschnitt',
    required this.color,
    this.collapsed = false,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? {};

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
        LineStyle.solid => 'Linie',
        LineStyle.dashed => 'Gestrichelt',
        LineStyle.dotted => 'Gepunktet',
      };
}

/// Verbindungslinie zwischen zwei Karten.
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
    List<BoardCard>? cards,
    List<BoardGroup>? groups,
    List<BoardLine>? lines,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        strands = strands ?? [],
        cards = cards ?? [],
        groups = groups ?? [],
        lines = lines ?? [],
        extra = extra ?? {};

  static const _known = {'id', 'name', 'order', 'updatedAt', 'deleted', 'strands', 'cards', 'groups', 'lines'};

  final String id;
  String name;
  int order;
  DateTime updatedAt;
  bool deleted;

  /// Tags, die in der Zeitleiste als Handlungsstrang (Zeile) erscheinen, in dieser Reihenfolge.
  List<String> strands;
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
        'cards': [for (final c in cards) c.toJson()],
        'groups': [for (final g in groups) g.toJson()],
        'lines': [for (final l in lines) l.toJson()],
      };

  factory Board.fromJson(Map<String, dynamic> j) => Board(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Board',
        order: j['order'] as int? ?? 0,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        deleted: j['deleted'] as bool? ?? false,
        strands: _strings(j['strands']),
        cards: [if (j['cards'] is List) for (final c in j['cards'] as List) ?BoardCard.fromJson(c)],
        groups: [if (j['groups'] is List) for (final g in j['groups'] as List) ?BoardGroup.fromJson(g)],
        lines: [if (j['lines'] is List) for (final l in j['lines'] as List) ?BoardLine.fromJson(l)],
        extra: _unknown(j, _known),
      );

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

// ---- Vorlagen ----
enum BoardTemplate { empty, threeActs, heroJourney }

extension BoardTemplateInfo on BoardTemplate {
  String get label => switch (this) {
        BoardTemplate.empty => 'Leer',
        BoardTemplate.threeActs => 'Drei Akte',
        BoardTemplate.heroJourney => 'Heldenreise',
      };
  String get description => switch (this) {
        BoardTemplate.empty => 'Freie Fläche ohne Abschnitte.',
        BoardTemplate.threeActs => 'Anfang, Konfrontation, Auflösung.',
        BoardTemplate.heroJourney => 'Die zwölf Stationen nach Vogler, in vier Farben.',
      };
}

const heroStations = [
  'Gewohnte Welt', 'Ruf des Abenteuers', 'Weigerung', 'Mentor', 'Über die Schwelle', 'Proben, Verbündete, Feinde',
  'Vordringen zur Höhle', 'Entscheidende Prüfung', 'Belohnung', 'Rückweg', 'Auferstehung', 'Rückkehr mit dem Elixier',
];

/// Abschnitte einer Vorlage. [colors] ist die Kategorie-Palette, [newId] erzeugt IDs.
List<BoardGroup> templateGroups(BoardTemplate t, List<int> colors, String Function() newId) {
  switch (t) {
    case BoardTemplate.empty:
      return [];
    case BoardTemplate.threeActs:
      const acts = [('Akt 1: Anfang', 0), ('Akt 2: Konfrontation', 2), ('Akt 3: Auflösung', 7)];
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
/// Zeitleiste eines Boards: Spalten = Abschnitte von links nach rechts (plus „Ohne Abschnitt“),
/// Zeilen = Handlungsstränge (Tags) plus „Weitere“. Eine Karte zählt zum ersten passenden Strang.
class Timeline {
  Timeline(this.columns, this.rows, this.cells);

  /// null = ohne Abschnitt.
  final List<BoardGroup?> columns;

  /// null = „Weitere“.
  final List<String?> rows;

  /// cells[row][column]
  final List<List<List<BoardCard>>> cells;
}

Timeline buildTimeline(Board b, List<String> Function(BoardCard c) tagsOf) {
  final sorted = [...b.groups]..sort((a, c) => a.x.compareTo(c.x));
  final cols = <BoardGroup?>[...sorted];
  final loose = b.cards.where((c) => b.groupAt(c) == null).toList();
  if (loose.isNotEmpty || cols.isEmpty) cols.add(null);
  final rows = <String?>[...b.strands, null];
  final cells = [for (final _ in rows) [for (final _ in cols) <BoardCard>[]]];
  for (final c in b.cards) {
    final g = b.groupAt(c);
    final ci = cols.indexWhere((x) => x?.id == g?.id);
    if (ci < 0) continue;
    final tags = tagsOf(c);
    final strand = b.strands.where(tags.contains).firstOrNull;
    final ri = rows.indexOf(strand);
    cells[ri][ci].add(c);
  }
  for (final row in cells) {
    for (final cell in row) {
      cell.sort((a, c) => a.y != c.y ? a.y.compareTo(c.y) : a.x.compareTo(c.x));
    }
  }
  return Timeline(cols, rows, cells);
}
