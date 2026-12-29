import 'i18n.dart';
import 'models.dart';
import 'store.dart';
import 'worldbuilding.dart';

/// Kommen alle Wörter von [query] in [text] vor? Groß- und Kleinschreibung zählt nicht,
/// leere Suche passt immer.
bool matchesQuery(String text, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final t = text.toLowerCase();
  return q.split(RegExp(r'\s+')).every(t.contains);
}

extension EntrySearch on AppStore {
  /// Alles, was man in einer Idee sieht: Titel, Text, Dateinamen, Tags und die Felder ihres Steckbriefs.
  String searchText(Entry e) {
    final out = StringBuffer('${e.title} ${e.text} ${e.files.join(' ')} ${e.tags.join(' ')}');
    for (final f in typeOf(e)?.fields ?? const <TypeField>[]) {
      switch (f.kind) {
        case FieldKind.text || FieldKind.longText || FieldKind.number || FieldKind.choice:
          out.write(' ${e.fieldText(f.id)}');
        case FieldKind.ref:
          for (final id in e.fieldRefs(f.id)) {
            final r = entry(id);
            if (r != null && !r.deleted) out.write(' ${r.title}');
          }
        case FieldKind.worldDate:
          final d = WorldDate.parse(e.fieldText(f.id));
          if (d != null) out.write(' ${d.format(world(worldOfEntry(e)) ?? World.standard())}');
        case FieldKind.image:
      }
    }
    return out.toString();
  }
}

enum HitKind { section, entry, category, world, board, map, event }

/// Ein Treffer der Schnellsuche (Strg+K).
class SearchHit {
  SearchHit(this.kind, this.title, {this.sub = '', this.rank = 0, this.entry, this.id, this.worldId, this.day, this.color});
  final HitKind kind;
  final String title, sub;

  /// Kleiner = weiter oben.
  final int rank;
  final Entry? entry;

  /// Kategorie, Welt, Storyboard, Landkarte bzw. Name des Bereichs.
  final String? id;
  final String? worldId;

  /// Termin: Tag im Kalender.
  final DateTime? day;
  final int? color;
}

/// Wie gut passt [title]? 0 = beginnt so, 1 = ein Wort beginnt so, 2 = enthält alles, null = gar nicht.
int? _titleRank(String title, String q) {
  final t = title.toLowerCase();
  if (t.startsWith(q)) return 0;
  if (t.contains(' $q') || t.contains('-$q')) return 1;
  return matchesQuery(t, q) ? 2 : null;
}

/// Stelle im Text rund um den ersten Treffer, für die zweite Zeile.
String _around(String text, String q) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final at = flat.toLowerCase().indexOf(q.split(RegExp(r'\s+')).first);
  if (at < 0) return '';
  final from = at < 24 ? 0 : flat.indexOf(' ', at - 24) + 1;
  return '${from > 0 ? '… ' : ''}${flat.substring(from, (from + 90).clamp(0, flat.length))}';
}

/// Sucht in allen Welten: Ideen, Kategorien, Welten, Storyboards, Landkarten und Termine.
/// Ohne Suchwort: die zuletzt bearbeiteten Ideen. [sections]: Bereiche der App (Schlüssel, Name).
List<SearchHit> searchEverything(AppStore store, String query, {Map<String, String> sections = const {}, DateTime? now}) {
  final q = query.trim().toLowerCase();
  final several = store.hasSeveralWorlds;
  String inWorld(String what, String worldId) => several ? '$what · ${store.world(worldId)?.name ?? ''}' : what;
  String title(Entry e) => e.title.trim().isEmpty ? tr('Ohne Titel') : e.title;
  String place(Entry e) => inWorld(store.category(e.categoryId)?.name ?? '', store.worldOfEntry(e));

  if (q.isEmpty) {
    final recent = store.entries.where((e) => !e.isEmpty).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final e in recent.take(8)) SearchHit(HitKind.entry, title(e), sub: place(e), entry: e)];
  }

  final out = <SearchHit>[];
  sections.forEach((key, name) {
    final r = _titleRank(name, q);
    if (r != null && r < 2) out.add(SearchHit(HitKind.section, name, sub: tr('Bereich'), rank: r * 10, id: key));
  });
  for (final e in store.entries) {
    final r = e.title.trim().isEmpty ? null : _titleRank(e.title, q);
    if (r != null) {
      out.add(SearchHit(HitKind.entry, title(e), sub: place(e), rank: r * 10 + 1, entry: e));
    } else if (matchesQuery(store.searchText(e), q)) {
      final where = _around(store.searchText(e).substring(e.title.length), q);
      out.add(SearchHit(HitKind.entry, title(e), sub: where.isEmpty ? place(e) : where, rank: 40, entry: e));
    }
  }
  void named(HitKind kind, String name, String what, String id, String worldId, int bonus, [int? color]) {
    final r = _titleRank(name, q);
    if (r != null) out.add(SearchHit(kind, name, sub: inWorld(what, worldId), rank: r * 10 + bonus, id: id, worldId: worldId, color: color));
  }

  for (final b in store.allBoards) {
    if (!AppStore.isRelationNet(b)) named(HitKind.board, b.name, tr('Storyboard'), b.id, store.boardWorld(b), 2);
  }
  for (final m in store.allMaps) {
    named(HitKind.map, m.name, tr('Landkarte'), m.id, store.world(m.worldId) == null ? defaultWorldId : m.worldId, 3);
  }
  for (final c in store.allCategories) {
    named(HitKind.category, c.name, tr('Kategorie'), c.id, store.categoryWorld(c), 4, c.color);
  }
  if (several) {
    for (final w in store.worlds) {
      final r = _titleRank(w.name, q);
      if (r != null) out.add(SearchHit(HitKind.world, w.name, sub: tr('Welt'), rank: r * 10 + 5, worldId: w.id));
    }
  }

  // Termine: jeder nur einmal, mit dem nächsten Mal ab heute (sonst dem letzten).
  final today = dayOf(now ?? DateTime.now());
  void event(String name, String more, DateTime day, String sub, [int? color]) {
    final r = _titleRank(name, q);
    if (r == null && !matchesQuery('$name $more', q)) return;
    out.add(SearchHit(HitKind.event, name.trim().isEmpty ? tr('Ohne Titel') : name, sub: sub, rank: r == null ? 41 : r * 10 + 6, day: day, color: color));
  }

  for (final ev in store.events) {
    var day = dayOf(ev.start);
    if (ev.isSeries) {
      final next = occurrences(ev.start, ev.repeat, today, addDays(today, 370), skip: ev.exDates.toSet());
      if (next.isNotEmpty) day = dayOf(next.first);
    }
    event(ev.title, '${ev.location} ${ev.note}', day, tr('Termin'));
  }
  final feeds = <String, ExternalEvent>{};
  for (final x in store.externalEvents) {
    final k = '${x.feed.url}|${x.title}|${x.location}';
    final old = feeds[k];
    final better = old == null ||
        (old.start.isBefore(today) ? x.start.isAfter(old.start) : !x.start.isBefore(today) && x.start.isBefore(old.start));
    if (better) feeds[k] = x;
  }
  for (final x in feeds.values) {
    event(x.title, '${x.location} ${x.description}', dayOf(x.start), x.feed.name, x.feed.color);
  }

  int byDate(SearchHit a, SearchHit b) {
    final (x, y) = (a.entry?.updatedAt, b.entry?.updatedAt);
    return x != null && y != null ? y.compareTo(x) : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  out.sort((a, b) => a.rank != b.rank ? a.rank.compareTo(b.rank) : byDate(a, b));
  return out;
}
