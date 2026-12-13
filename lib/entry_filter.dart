import 'package:path/path.dart' as p;

import 'models.dart';
import 'i18n.dart';

enum EntrySort {
  newest('Neueste zuerst'),
  oldest('Älteste zuerst'),
  edited('Zuletzt bearbeitet'),
  title('Titel A–Z');

  const EntrySort(this._label);
  final String _label;
  String get label => tr(_label);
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
  }) : tags = tags ?? {};

  EntrySort sort;

  /// Die Idee muss alle diese Tags haben.
  Set<String> tags;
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
    if (tags.isNotEmpty && !tags.every(e.tags.contains)) return false;
    return true;
  }

  /// Filtert und sortiert. Angeheftete Ideen stehen immer oben.
  List<Entry> apply(Iterable<Entry> entries, {String? categoryId, String query = ''}) {
    final q = query.trim().toLowerCase();
    final list = entries
        .where((e) => categoryId == null || e.categoryId == categoryId)
        .where((e) =>
            q.isEmpty || '${e.title} ${e.text} ${e.files.join(' ')} ${e.tags.join(' ')}'.toLowerCase().contains(q))
        .where(matches)
        .toList();
    int bySort(Entry a, Entry b) => switch (sort) {
          EntrySort.newest => b.createdAt.compareTo(a.createdAt),
          EntrySort.oldest => a.createdAt.compareTo(b.createdAt),
          EntrySort.edited => b.updatedAt.compareTo(a.updatedAt),
          EntrySort.title => _titleKey(a).compareTo(_titleKey(b)),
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
