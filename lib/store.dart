import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'category_merge.dart';
import 'entry_filter.dart';
import 'holidays.dart';
import 'ics.dart';
import 'models.dart';
import 'sync/sync_service.dart';

const _uuid = Uuid();

const categoryColors = <int>[
  0xFF4F46E5, // Indigo
  0xFF0F766E, // Petrol
  0xFFB45309, // Bernstein
  0xFFBE185D, // Pink
  0xFF0E7490, // Cyan
  0xFF7C3AED, // Violett
  0xFF15803D, // Grün
  0xFFB91C1C, // Rot
];

const imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};

bool isImageFile(String name) => imageExtensions.contains(p.extension(name).toLowerCase());

/// Zentrale Datenhaltung: liest und schreibt die Dateien im Datenordner.
///
/// Aufbau des Datenordners (wird später 1:1 mit Dropbox abgeglichen):
///   `categories/<id>.json`
///   `entries/<id>/entry.json`
///   `entries/<id>/files/<dateiname>`
///   `events/<id>.json`
class AppStore extends ChangeNotifier {
  late Directory root;
  late Directory cacheDir;
  late SharedPreferences prefs;
  late final SyncService sync;
  bool _syncReady = false;

  /// Meldet eine gespeicherte Änderung für den automatischen Abgleich.
  void _changed() {
    if (_syncReady) sync.markChanged();
  }

  final Map<String, IdeaCategory> _categories = {};
  final Map<String, Entry> _entries = {};
  final Map<String, CalEvent> _events = {};
  List<ExternalEvent> externalEvents = [];
  DateTime? lastFeedRefresh;
  String? feedError;

  // ---- Einstellungen ----
  ThemeModeSetting get themeMode => ThemeModeSetting.values.byName(prefs.getString('themeMode') ?? 'system');
  set themeMode(ThemeModeSetting m) {
    prefs.setString('themeMode', m.name);
    notifyListeners();
  }

  /// Kategorie für Schnell-Notizen und geteilte Inhalte (pro Gerät). Standard: Inspiration.
  String get quickNoteCategoryId {
    final id = prefs.getString('quickNoteCategory');
    if (id != null && category(id) != null) return id;
    if (category(defaultInspirationId) != null) return defaultInspirationId;
    return categories.first.id;
  }

  set quickNoteCategoryId(String id) {
    prefs.setString('quickNoteCategory', id);
    notifyListeners();
  }

  String get bundesland => prefs.getString('bundesland') ?? 'NW';
  set bundesland(String s) {
    prefs.setString('bundesland', s);
    _holidayCache.clear();
    notifyListeners();
  }

  List<IcsFeed> get feeds {
    final raw = prefs.getString('feeds');
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => IcsFeed.fromJson(e as Map<String, dynamic>)).toList();
  }

  set feeds(List<IcsFeed> f) {
    prefs.setString('feeds', jsonEncode(f.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  /// Filter der Pinnwand. Die Sortierung merkt sich jedes Gerät, die übrigen Filter gelten bis zum Neustart.
  late final EntryFilter filter = EntryFilter(
    sort: EntrySort.values.asNameMap()[prefs.getString('entrySort')] ?? EntrySort.newest,
  );

  void updateFilter(void Function(EntryFilter f) change) {
    change(filter);
    prefs.setString('entrySort', filter.sort.name);
    notifyListeners();
  }

  /// Läuft als Mini-Kalender auf dem Desktop: nur lesen, kein Dropbox-Abgleich (das macht die große App).
  bool widgetMode = false;

  Future<void> init({bool widgetMode = false}) async {
    this.widgetMode = widgetMode;
    prefs = await SharedPreferences.getInstance();
    root = Directory(p.join(await _documentsPath(), 'Ideenablage'));
    cacheDir = Directory(p.join((await getApplicationSupportDirectory()).path, 'ics_cache'));
    for (final d in ['categories', 'entries', 'events']) {
      await Directory(p.join(root.path, d)).create(recursive: true);
    }
    await cacheDir.create(recursive: true);
    await reload();
    if (_categories.isEmpty && !widgetMode) {
      await saveCategory(IdeaCategory(id: defaultWorldbuildingId, name: 'Worldbuilding', color: categoryColors[0], order: 0));
      await saveCategory(IdeaCategory(id: defaultInspirationId, name: 'Inspiration', color: categoryColors[3], order: 1));
    }
    await _loadFeedsFromCache();
    unawaited(refreshFeeds());
    sync = SyncService(this)..addListener(notifyListeners);
    if (widgetMode) return;
    _syncReady = true;
    if (sync.connected && sync.autoSync) unawaited(sync.sync());
  }

  /// Dokumente-Ordner; unter Linux ohne xdg-user-dirs fällt er auf ~/Documents zurück.
  Future<String> _documentsPath() async {
    try {
      return (await getApplicationDocumentsDirectory()).path;
    } catch (_) {
      final home = Platform.environment['HOME'];
      if (home != null) return p.join(home, 'Documents');
      return (await getApplicationSupportDirectory()).path;
    }
  }

  /// Liest alle Daten neu von der Platte (z. B. nach dem Sync).
  Future<void> reload() async {
    _categories.clear();
    _entries.clear();
    _events.clear();
    await for (final f in Directory(p.join(root.path, 'categories')).list()) {
      final c = await _readJson(f, IdeaCategory.fromJson);
      if (c != null) _categories[c.id] = c;
    }
    await for (final d in Directory(p.join(root.path, 'entries')).list()) {
      if (d is! Directory) continue;
      final e = await _readJson(File(p.join(d.path, 'entry.json')), Entry.fromJson);
      if (e == null) continue;
      final filesDir = Directory(p.join(d.path, 'files'));
      if (await filesDir.exists()) {
        e.files = await filesDir.list().where((f) => f is File).map((f) => p.basename(f.path)).toList()
          ..sort();
      }
      _entries[e.id] = e;
    }
    await for (final f in Directory(p.join(root.path, 'events')).list()) {
      final ev = await _readJson(f, CalEvent.fromJson);
      if (ev != null) _events[ev.id] = ev;
    }
    await _mergeDuplicateCategories();
    notifyListeners();
  }

  /// Führt gleichnamige Kategorien zusammen (z. B. doppelte Standardkategorien nach dem Sync).
  /// Ideen der doppelten Kategorie wandern in die behaltene, die doppelte wird gelöscht.
  Future<void> _mergeDuplicateCategories() async {
    final redirects = findDuplicateCategories(_categories.values);
    if (redirects.isEmpty) return;
    for (final e in _entries.values.toList()) {
      final target = redirects[e.categoryId];
      if (target == null) continue;
      e.categoryId = target;
      await saveEntry(e);
    }
    for (final id in redirects.keys) {
      final c = _categories[id]!;
      c.deleted = true;
      await saveCategory(c);
    }
  }

  Future<T?> _readJson<T>(FileSystemEntity f, T Function(Map<String, dynamic>) parse) async {
    if (f is! File || !f.path.endsWith('.json') || !await f.exists()) return null;
    try {
      return parse(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Kann ${f.path} nicht lesen: $e');
      return null;
    }
  }

  Future<void> _writeJson(String path, Map<String, dynamic> json) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(json));
    await tmp.rename(path);
  }

  // ---- Kategorien ----
  List<IdeaCategory> get categories =>
      _categories.values.where((c) => !c.deleted).toList()..sort((a, b) => a.order.compareTo(b.order));

  IdeaCategory? category(String id) {
    final c = _categories[id];
    return c == null || c.deleted ? null : c;
  }

  Future<IdeaCategory> addCategory(String name, int color) async {
    // Gibt es den Namen schon, wird keine zweite Kategorie angelegt.
    for (final c in categories) {
      if (normalizeCategoryName(c.name) == normalizeCategoryName(name)) return c;
    }
    final order = categories.isEmpty ? 0 : categories.last.order + 1;
    final c = IdeaCategory(id: _uuid.v4(), name: name, color: color, order: order);
    await saveCategory(c);
    return c;
  }

  Future<void> saveCategory(IdeaCategory c) async {
    c.updatedAt = DateTime.now();
    _categories[c.id] = c;
    await _writeJson(p.join(root.path, 'categories', '${c.id}.json'), c.toJson());
    _changed();
    notifyListeners();
  }

  /// Löscht eine Kategorie; ihre Einträge wandern in [moveTo].
  Future<void> deleteCategory(IdeaCategory c, IdeaCategory moveTo) async {
    for (final e in entries.where((e) => e.categoryId == c.id).toList()) {
      e.categoryId = moveTo.id;
      await saveEntry(e);
    }
    c.deleted = true;
    await saveCategory(c);
  }

  // ---- Einträge ----
  List<Entry> get entries =>
      _entries.values.where((e) => !e.deleted).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  Entry? entry(String id) => _entries[id];

  Future<Entry> createEntry(String categoryId) async {
    final e = Entry(id: _uuid.v4(), categoryId: categoryId);
    await saveEntry(e);
    return e;
  }

  Future<void> saveEntry(Entry e) async {
    e.updatedAt = DateTime.now();
    _entries[e.id] = e;
    await _writeJson(p.join(root.path, 'entries', e.id, 'entry.json'), e.toJson());
    _changed();
    notifyListeners();
  }

  /// Löschen hinterlässt eine Markierung, damit der Sync es auf andere Geräte überträgt.
  Future<void> deleteEntry(Entry e) async {
    final filesDir = Directory(p.join(root.path, 'entries', e.id, 'files'));
    if (await filesDir.exists()) await filesDir.delete(recursive: true);
    e.files = [];
    e.title = '';
    e.text = '';
    e.reminderAt = null;
    e.tags = [];
    e.links = [];
    e.calendarLinks = [];
    e.pinned = false;
    e.deleted = true;
    await saveEntry(e);
  }

  Future<void> togglePinned(Entry e) async {
    e.pinned = !e.pinned;
    await saveEntry(e);
  }

  // ---- Verknüpfungen ----
  /// Alle Ideen, die mit [e] verknüpft sind, egal in welcher der beiden Ideen die Verknüpfung gespeichert ist.
  List<Entry> linkedEntries(Entry e) {
    final list = entries.where((x) => x.id != e.id && (e.links.contains(x.id) || x.links.contains(e.id))).toList();
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return list;
  }

  Future<void> addLink(Entry from, Entry to) async {
    if (from.id == to.id || linkedEntries(from).any((x) => x.id == to.id)) return;
    from.links = [...from.links, to.id];
    await saveEntry(from);
  }

  /// Entfernt die Verknüpfung, egal auf welcher Seite sie gespeichert ist.
  Future<void> removeLink(Entry a, Entry b) async {
    if (a.links.contains(b.id)) {
      a.links = a.links.where((x) => x != b.id).toList();
      await saveEntry(a);
    }
    if (b.links.contains(a.id)) {
      b.links = b.links.where((x) => x != a.id).toList();
      await saveEntry(b);
    }
  }

  // ---- Tags ----
  /// Alle benutzten Tags mit Anzahl der Ideen, alphabetisch.
  Map<String, int> get tagCounts {
    final counts = <String, int>{};
    for (final e in entries) {
      for (final t in e.tags) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    final keys = counts.keys.toList()..sort();
    return {for (final k in keys) k: counts[k]!};
  }

  Future<void> addTag(Entry e, String raw) async {
    final t = normalizeTag(raw);
    if (t.isEmpty || e.tags.contains(t)) return;
    e.tags = [...e.tags, t];
    await saveEntry(e);
  }

  Future<void> removeTag(Entry e, String tag) async {
    e.tags = e.tags.where((t) => t != tag).toList();
    await saveEntry(e);
  }

  /// Benennt einen Tag in allen Ideen um. Gibt es den neuen Namen schon, werden beide zusammengelegt.
  Future<void> renameTag(String from, String to) async {
    final t = normalizeTag(to);
    if (t.isEmpty || t == from) return;
    for (final e in entries.where((e) => e.tags.contains(from)).toList()) {
      e.tags = {for (final x in e.tags) x == from ? t : x}.toList();
      await saveEntry(e);
    }
    if (filter.tags.remove(from)) filter.tags.add(t);
    notifyListeners();
  }

  /// Entfernt einen Tag aus allen Ideen.
  Future<void> deleteTag(String tag) async {
    for (final e in entries.where((e) => e.tags.contains(tag)).toList()) {
      await removeTag(e, tag);
    }
    filter.tags.remove(tag);
    notifyListeners();
  }

  String filePath(Entry e, String name) => p.join(root.path, 'entries', e.id, 'files', name);

  Future<void> addFiles(Entry e, List<PlatformFile> picked) => _addFiles(e, [
        for (final f in picked)
          (
            f.name,
            (File target) async {
              final src = f.path;
              if (src != null) {
                await File(src).copy(target.path);
              } else {
                await target.writeAsBytes(await f.readAsBytes());
              }
            }
          ),
      ]);

  /// Übernimmt Dateien von der Platte (z. B. aus „Teilen mit“) in die Dateiablage.
  Future<void> addFilePaths(Entry e, List<String> paths) => _addFiles(e, [
        for (final path in paths) (p.basename(path), (File target) => File(path).copy(target.path)),
      ]);

  Future<void> _addFiles(Entry e, List<(String, Future<void> Function(File target))> items) async {
    final dir = Directory(p.join(root.path, 'entries', e.id, 'files'));
    await dir.create(recursive: true);
    for (final (rawName, write) in items) {
      var name = rawName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final base = p.basenameWithoutExtension(name);
      final ext = p.extension(name);
      var i = 2;
      while (e.files.contains(name)) {
        name = '$base ($i)$ext';
        i++;
      }
      await write(File(p.join(dir.path, name)));
      e.files = [...e.files, name]..sort();
    }
    await saveEntry(e);
  }

  Future<void> removeFile(Entry e, String name) async {
    final f = File(filePath(e, name));
    if (await f.exists()) await f.delete();
    e.files = e.files.where((x) => x != name).toList();
    await saveEntry(e);
  }

  // ---- Eigene Termine ----
  List<CalEvent> get events => _events.values.where((e) => !e.deleted).toList()..sort((a, b) => a.start.compareTo(b.start));

  Future<CalEvent> createEvent(String title, DateTime start,
      {bool allDay = true, int? reminderMinutes, String note = '', List<String>? entryIds}) async {
    final ev = CalEvent(
        id: _uuid.v4(), title: title, start: start, allDay: allDay, reminderMinutes: reminderMinutes, note: note, entryIds: entryIds);
    await saveEvent(ev);
    return ev;
  }

  Future<void> saveEvent(CalEvent ev) async {
    ev.updatedAt = DateTime.now();
    _events[ev.id] = ev;
    await _writeJson(p.join(root.path, 'events', '${ev.id}.json'), ev.toJson());
    _changed();
    notifyListeners();
  }

  Future<void> deleteEvent(CalEvent ev) async {
    ev.deleted = true;
    ev.entryIds = [];
    await saveEvent(ev);
  }

  // ---- Termine mit Ideen verknüpfen ----
  /// Ideen eines Termins (gelöschte Ideen fallen weg).
  List<Entry> entriesOfEvent(CalEvent ev) => [
        for (final id in ev.entryIds)
          if (_entries[id] case final e? when !e.deleted) e,
      ];

  /// Termine, mit denen eine Idee verknüpft ist, nach Datum.
  List<CalEvent> eventsOfEntry(Entry e) => events.where((ev) => ev.entryIds.contains(e.id)).toList();

  Future<void> linkEvent(CalEvent ev, Entry e) async {
    if (ev.entryIds.contains(e.id)) return;
    ev.entryIds = [...ev.entryIds, e.id];
    await saveEvent(ev);
  }

  /// Ideen, die mit einem Abo-Termin (Google) verknüpft sind.
  List<Entry> entriesOfExternal(ExternalEvent x) =>
      x.key.isEmpty ? [] : entries.where((e) => e.calendarLinks.any((l) => l.key == x.key)).toList();

  /// Abo-Termine einer Idee: aktuelle Daten aus dem Abo, sonst die gespeicherten.
  List<(CalendarLink, ExternalEvent?)> externalOfEntry(Entry e) => [
        for (final l in e.calendarLinks) (l, externalEvents.where((x) => x.key == l.key).firstOrNull),
      ]..sort((a, b) => (a.$2?.start ?? a.$1.start).compareTo(b.$2?.start ?? b.$1.start));

  Future<void> linkExternal(ExternalEvent x, Entry e) async {
    if (x.key.isEmpty || e.calendarLinks.any((l) => l.key == x.key)) return;
    e.calendarLinks = [...e.calendarLinks, CalendarLink(key: x.key, title: x.title, start: x.start, allDay: x.allDay)];
    await saveEntry(e);
  }

  Future<void> unlinkExternal(String key, Entry e) async {
    if (!e.calendarLinks.any((l) => l.key == key)) return;
    e.calendarLinks = e.calendarLinks.where((l) => l.key != key).toList();
    await saveEntry(e);
  }

  Future<void> unlinkEvent(CalEvent ev, Entry e) async {
    if (!ev.entryIds.contains(e.id)) return;
    ev.entryIds = ev.entryIds.where((x) => x != e.id).toList();
    await saveEvent(ev);
  }

  // ---- Feiertage ----
  final Map<int, List<Holiday>> _holidayCache = {};
  List<Holiday> holidays(int year) => _holidayCache.putIfAbsent(year, () => holidaysFor(year, bundesland));

  // ---- Kalender-Abos (iCal) ----
  String _cacheFile(IcsFeed f) => p.join(cacheDir.path, '${f.url.hashCode.toUnsigned(32)}.ics');

  /// Liest Einstellungen, Daten und abonnierte Kalender neu von der Platte (Mini-Kalender:
  /// die große App ändert sie nebenher).
  Future<void> reloadAll() async {
    await prefs.reload();
    _holidayCache.clear();
    await reload();
    await _loadFeedsFromCache();
  }

  Future<void> _loadFeedsFromCache() async {
    final list = <ExternalEvent>[];
    for (final f in feeds) {
      final file = File(_cacheFile(f));
      if (await file.exists()) list.addAll(_parseFeed(f, await file.readAsString()));
    }
    externalEvents = list;
    notifyListeners();
  }

  List<ExternalEvent> _parseFeed(IcsFeed f, String raw) {
    final now = DateTime.now();
    return parseIcs(raw, from: DateTime(now.year - 1), to: DateTime(now.year + 2))
        .map((e) => ExternalEvent(title: e.title, start: e.start, end: e.end, allDay: e.allDay, feed: f, key: e.key))
        .toList();
  }

  bool refreshing = false;

  /// Lädt alle abonnierten Kalender neu. Fehler werden gemerkt, alte Daten bleiben.
  Future<void> refreshFeeds() async {
    if (refreshing) return;
    refreshing = true;
    feedError = null;
    notifyListeners();
    final list = <ExternalEvent>[];
    for (final f in feeds) {
      final url = f.url.trim().replaceFirst(RegExp(r'^webcal://', caseSensitive: false), 'https://');
      try {
        final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
        if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
        final body = utf8.decode(res.bodyBytes, allowMalformed: true);
        if (!body.contains('BEGIN:VCALENDAR')) throw 'kein iCal-Kalender';
        await File(_cacheFile(f)).writeAsString(body);
        list.addAll(_parseFeed(f, body));
      } catch (e) {
        feedError = '„${f.name}“ konnte nicht geladen werden ($e).';
        final file = File(_cacheFile(f));
        if (await file.exists()) list.addAll(_parseFeed(f, await file.readAsString()));
      }
    }
    externalEvents = list;
    lastFeedRefresh = DateTime.now();
    refreshing = false;
    notifyListeners();
  }

  // ---- Kalender-Abfrage ----
  List<DayItem> itemsOn(DateTime day) {
    bool same(DateTime a) => a.year == day.year && a.month == day.month && a.day == day.day;
    final items = <DayItem>[];
    for (final h in holidays(day.year)) {
      if (same(h.date)) items.add(DayItem(DayItemKind.holiday, h.name, official: h.official));
    }
    for (final ev in events) {
      if (same(ev.start)) items.add(DayItem(DayItemKind.event, ev.title, event: ev, time: ev.allDay ? null : ev.start));
    }
    for (final ex in externalEvents) {
      final endDay = ex.allDay && ex.end != null ? ex.end!.subtract(const Duration(days: 1)) : ex.start;
      final d0 = DateTime(ex.start.year, ex.start.month, ex.start.day);
      final d1 = DateTime(endDay.year, endDay.month, endDay.day);
      if (!day.isBefore(d0) && !day.isAfter(d1)) {
        items.add(DayItem(DayItemKind.external, ex.title, external: ex, time: ex.allDay ? null : ex.start));
      }
    }
    for (final e in entries) {
      if (e.reminderAt != null && same(e.reminderAt!)) {
        items.add(DayItem(DayItemKind.reminder, e.title.isEmpty ? 'Ohne Titel' : e.title, entry: e, time: e.reminderAt));
      }
    }
    for (final e in entries) {
      if (same(e.createdAt)) items.add(DayItem(DayItemKind.idea, e.title.isEmpty ? 'Ohne Titel' : e.title, entry: e));
    }
    return items;
  }
}

enum ThemeModeSetting { system, light, dark }

enum DayItemKind { holiday, event, external, reminder, idea }

class DayItem {
  DayItem(this.kind, this.label, {this.entry, this.event, this.external, this.time, this.official = true});
  final DayItemKind kind;
  final String label;
  final Entry? entry;
  final CalEvent? event;
  final ExternalEvent? external;
  final DateTime? time;
  final bool official;
}
