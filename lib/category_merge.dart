import 'models.dart';
import 'worldbuilding.dart';

/// Feste IDs der Standardkategorien. Dadurch legen alle Geräte dieselben Dateien an
/// und der Sync erzeugt keine Doppelten mehr.
const defaultWorldbuildingId = 'default-worldbuilding';
const defaultInspirationId = 'default-inspiration';

String normalizeCategoryName(String name) => name.trim().toLowerCase();

/// Findet gleichnamige Kategorien derselben Welt (Groß-/Kleinschreibung egal) und bestimmt je Name,
/// welche behalten wird. Ergebnis: ID der doppelten Kategorie → ID der behaltenen.
///
/// Die Wahl ist auf allen Geräten gleich (Standard-ID zuerst, sonst die kleinste ID),
/// damit Handy und Desktop beim Bereinigen zum selben Ergebnis kommen.
Map<String, String> findDuplicateCategories(Iterable<IdeaCategory> categories) {
  final groups = <String, List<IdeaCategory>>{};
  for (final c in categories) {
    if (c.deleted) continue;
    // Gleichnamige Kategorien in verschiedenen Welten sind gewollt (z. B. „Figuren“ in zwei Welten).
    groups.putIfAbsent('${worldOfCategory(c)}\u0000${normalizeCategoryName(c.name)}', () => []).add(c);
  }
  final redirects = <String, String>{};
  for (final group in groups.values) {
    if (group.length < 2) continue;
    group.sort((a, b) {
      final ad = a.id.startsWith('default-') ? 0 : 1;
      final bd = b.id.startsWith('default-') ? 0 : 1;
      if (ad != bd) return ad.compareTo(bd);
      return a.id.compareTo(b.id);
    });
    final keep = group.first.id;
    for (final c in group.skip(1)) {
      redirects[c.id] = keep;
    }
  }
  return redirects;
}
