import 'package:path/path.dart' as p;

import 'models.dart';
import 'search.dart' show matchesQuery;
import 'i18n.dart';

enum EntrySort {
  newest('Neueste zuerst'),
  oldest('Älteste zuerst'),
  edited('Zuletzt bearbeitet'),
  title('Titel A–Z'),
  manual('Eigene Reihenfolge'),
  category('Nach Kategorie'),
  tag('Nach Tag'),
  kind('Nach Inhalt');

  const EntrySort(this._label);
  final String _label;
  String get label => tr(_label);

  /// Diese Sortierungen zeigen die Ideen in Gruppen mit Überschrift.
  bool get grouped => this == category || this == tag || this == kind;

  /// Karten lassen sich nur in einer durchgehenden Liste verschieben.
  bool get draggable => !grouped;
}

/// Art des Inhalts einer Idee (für „Nach Inhalt“).
enum EntryKind {
  images('Mit Bildern'),
  documents('Mit Dokumenten'),
  text('Nur Text');

  const EntryKind(this._label);
  final String _label;
  String get label => tr(_label);

  static EntryKind of(Entry e) {
    if (e.files.any(_isImage)) return images;
    if (e.files.isNotEmpty) return documents;
    return text;
  }
}

/// Eine Gruppe auf der Pinnwand (bei „Nach Kategorie / Tag / Inhalt“).
class EntryGroup {
  EntryGroup(this.title, this.entries, {this.categoryId, this.tag});
  final String title;
  final List<Entry> entries;

  /// Gruppe einer Kategorie (für die Farbe) oder eines Tags.
  final String? categoryId;
  final String? tag;
}

const _imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};
bool _isImage(String name) => _imageExtensions.contains(p.extension(name).toLowerCase());

/// Filter und Sortierung der Pinnwand. Die Kategorie wird getrennt über die Kategorie-Knöpfe gewählt.
class EntryFilter {
  EntryFilter({
    this.sort = EntrySort.newest,
    Set<String>? tags,
    this.onlyFiles = false,
    this.onlyImages = false,
    this.onlyReminder = false,
    this.anyTag = false,
  }) : tags = tags ?? {};

  EntrySort sort;

  /// Eigene Reihenfolge (IDs), gilt für „Eigene Reihenfolge“. Wird vom Store gesetzt.
  List<String> manualOrder = [];

  /// Gewählte Tags: die Idee muss alle haben, mit [anyTag] reicht einer davon.
  Set<String> tags;
  bool anyTag;
  bool onlyFiles;
  bool onlyImages;
  bool onlyReminder;

  /// Anzahl aktiver Filter (ohne Sortierung), für die Anzeige am Filter-Knopf.
  int get activeCount => tags.length + (onlyFiles ? 1 : 0) + (onlyImages ? 1 : 0) + (onlyReminder ? 1 : 0);

  void clear() {
    tags = {};
    onlyFiles = false;
    onlyImages = false;
    onlyReminder = false;
  }

  bool matches(Entry e) {
    if (onlyFiles && e.files.isEmpty) return false;
    if (onlyImages && !e.files.any(_isImage)) return false;
    if (onlyReminder && e.reminderAt == null) return false;
    if (tags.isNotEmpty && !(anyTag ? tags.any(e.tags.contains) : tags.every(e.tags.contains))) return false;
    return true;
  }

  /// Filtert und sortiert. Angeheftete Ideen stehen immer oben.
  /// [textOf]: worin gesucht wird, sonst Titel, Text, Dateinamen und Tags.
  List<Entry> apply(Iterable<Entry> entries, {String? categoryId, String query = '', String Function(Entry e)? textOf}) {
    textOf ??= (e) => '${e.title} ${e.text} ${e.files.join(' ')} ${e.tags.join(' ')}';
    final searching = query.trim().isNotEmpty;
    final list = entries
        .where((e) => categoryId == null || e.categoryId == categoryId)
        .where((e) => !searching || matchesQuery(textOf!(e), query))
        .where(matches)
        .toList();
    final pos = {for (var i = 0; i < manualOrder.length; i++) manualOrder[i]: i};
    int bySort(Entry a, Entry b) => switch (sort) {
          EntrySort.oldest => a.createdAt.compareTo(b.createdAt),
          EntrySort.edited => b.updatedAt.compareTo(a.updatedAt),
          EntrySort.title => _titleKey(a).compareTo(_titleKey(b)),
          // Noch nicht einsortierte (neue) Ideen stehen vorne, neueste zuerst.
          EntrySort.manual => switch ((pos[a.id], pos[b.id])) {
              (null, null) => b.createdAt.compareTo(a.createdAt),
              (null, _) => -1,
              (_, null) => 1,
              (final x?, final y?) => x.compareTo(y),
            },
          // Gruppen sortieren innen nach Erstelldatum, neueste zuerst.
          _ => b.createdAt.compareTo(a.createdAt),
        };
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return bySort(a, b);
    });
    return list;
  }

  static String _titleKey(Entry e) {
    final t = e.title.trim().toLowerCase();
    // Ideen ohne Titel ans Ende
    return t.isEmpty ? '\u{FFFF}' : t;
  }
}

/// Erster Tag einer Idee (alphabetisch), nach dem sie bei „Nach Tag“ einsortiert wird.
String? groupTag(Entry e) => e.tags.isEmpty ? null : ([...e.tags]..sort()).first;

/// Teilt die (schon sortierte) Liste in Gruppen. Angeheftete Ideen bilden eine eigene Gruppe oben.
/// [categories] in der Reihenfolge der Kategorie-Knöpfe.
List<EntryGroup> groupEntries(List<Entry> sorted, EntrySort sort, List<IdeaCategory> categories) {
  final pinned = sorted.where((e) => e.pinned).toList();
  final rest = sorted.where((e) => !e.pinned).toList();
  final out = <EntryGroup>[if (pinned.isNotEmpty) EntryGroup(tr('Angeheftet'), pinned)];
  switch (sort) {
    case EntrySort.category:
      final known = <String>{};
      for (final c in categories) {
        known.add(c.id);
        final list = rest.where((e) => e.categoryId == c.id).toList();
        if (list.isNotEmpty) out.add(EntryGroup(c.name, list, categoryId: c.id));
      }
      final other = rest.where((e) => !known.contains(e.categoryId)).toList();
      if (other.isNotEmpty) out.add(EntryGroup(tr('Ohne Kategorie'), other));
    case EntrySort.tag:
      final byTag = <String, List<Entry>>{};
      final none = <Entry>[];
      for (final e in rest) {
        final t = groupTag(e);
        if (t == null) {
          none.add(e);
        } else {
          byTag.putIfAbsent(t, () => []).add(e);
        }
      }
      for (final t in byTag.keys.toList()..sort()) {
        out.add(EntryGroup('#$t', byTag[t]!, tag: t));
      }
      if (none.isNotEmpty) out.add(EntryGroup(tr('Ohne Tag'), none));
    case EntrySort.kind:
      for (final k in EntryKind.values) {
        final list = rest.where((e) => EntryKind.of(e) == k).toList();
        if (list.isNotEmpty) out.add(EntryGroup(k.label, list));
      }
    default:
      return [EntryGroup('', sorted)];
  }
  return out;
}

/// Neue eigene Reihenfolge, nachdem [moved] auf die Karte [target] gezogen wurde.
/// [current] ist die ganze Liste in der Reihenfolge, die gerade gilt.
/// Nach unten gezogen landet die Karte hinter dem Ziel, nach oben davor.
List<String> reorderIds(List<String> current, String moved, String target) {
  if (moved == target) return current;
  final from = current.indexOf(moved);
  final to = current.indexOf(target);
  if (from < 0 || to < 0) return current;
  final out = [...current]..removeAt(from);
  final at = out.indexOf(target);
  out.insert(from < to ? at + 1 : at, moved);
  return out;
}
