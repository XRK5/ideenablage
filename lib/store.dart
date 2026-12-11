import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'app_info.dart';
import 'backup.dart';
import 'category_merge.dart';
import 'export.dart';
import 'entry_filter.dart';
import 'holidays.dart';
import 'ics.dart';
import 'models.dart';
import 'storyboard_model.dart';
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
///   `tags/<hash>.json`   (Tag-Farben)
///   `done/<hash>.json`   (Erledigt-Haken für Google-/Abo-Termine)
///   `boards/<id>.json`   (Storyboards)
class AppStore extends ChangeNotifier {
  late Directory root;
  late Directory cacheDir;
  late AutoBackups autoBackups;

  /// Die Daten stammen von einer neueren App-Version (format.json). Dann wird nicht abgeglichen.
  bool formatTooNew = false;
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
  final Map<String, TagStyle> _tagStyles = {};
  final Map<String, ExternalDone> _externalDone = {};
  final Map<String, Board> _boards = {};
  List<ExternalEvent> externalEvents = [];
  DateTime? lastFeedRefresh;
  String? feedError;

  // ---- Einstellungen ----
  ThemeModeSetting get themeMode => ThemeModeSetting.values.byName(prefs.getString('themeMode') ?? 'system');
  set themeMode(ThemeModeSetting m) {
    prefs.setString('themeMode', m.name);
    themeModeNotifier.value = m;
    notifyListeners();
  }

  /// Nur für das Farbschema: so muss nicht bei jeder Änderung die ganze App neu aufgebaut werden.
  late final themeModeNotifier = ValueNotifier<ThemeModeSetting>(themeMode);

  /// Zählt jede Änderung hoch (für Zwischenspeicher wie den Kalender-Tagesindex).
  int _version = 0;
  int get version => _version;

  @override
  void notifyListeners() {
    _version++;
    _dayIndex = null;
    super.notifyListeners();
    _touchStamp();
  }

  /// Datei, an der der Mini-Kalender erkennt, dass sich etwas geändert hat (statt alle 30 s alles neu zu lesen).
  File get changeStamp => File(p.join(cacheDir.path, '..', 'geaendert.stamp'));
  Timer? _stampTimer;
  void _touchStamp() {
    if (widgetMode || !_initDone) return;
    _stampTimer?.cancel();
    _stampTimer = Timer(const Duration(milliseconds: 500), () async {
      try {
        await changeStamp.writeAsString('$_version');
      } catch (_) {}
    });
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

  bool _initDone = false;

  Future<void> init({bool widgetMode = false}) async {
    this.widgetMode = widgetMode;
    prefs = await SharedPreferences.getInstance();
    root = Directory(p.join(await _documentsPath(), 'Ideenablage'));
    final support = (await getApplicationSupportDirectory()).path;
    cacheDir = Directory(p.join(support, 'ics_cache'));
    autoBackups = AutoBackups(Directory(p.join(support, 'backups')));
    for (final d in ['categories', 'entries', 'events', 'tags', 'done', 'boards']) {
      await Directory(p.join(root.path, d)).create(recursive: true);
    }
    await cacheDir.create(recursive: true);
    await reload();
    if (_categories.isEmpty && !widgetMode) {
      await saveCategory(IdeaCategory(id: defaultWorldbuildingId, name: 'Worldbuilding', color: categoryColors[0], order: 0));
      await saveCategory(IdeaCategory(id: defaultInspirationId, name: 'Inspiration', color: categoryColors[3], order: 1));
    }
    await _loadFeedsFromCache();
    // Der Mini-Kalender lädt nur, wenn die große App nicht kürzlich geladen hat.
    unawaited(refreshFeeds(ifOlderThan: widgetMode ? feedMaxAge : null));
    sync = SyncService(this)..addListener(notifyListeners);
    _initDone = true;
    if (widgetMode) return;
    await _writeFormatFile();
    _syncReady = true;
    unawaited(_startup());
  }

  /// Nach einem App-Update erst ein automatisches Backup, dann der erste Abgleich.
  Future<void> _startup() async {
    final last = prefs.getString('lastAppVersion');
    if (last != appVersion) {
      if (_entries.isNotEmpty) {
        try {
          await autoBackups.create(root.path, last == null ? 'Erster Start mit Version $appVersion' : 'Update $last → $appVersion');
        } catch (e) {
          debugPrint('Automatisches Backup fehlgeschlagen: $e');
        }
      }
      await prefs.setString('lastAppVersion', appVersion);
    }
    if (sync.connected && sync.autoSync) await sync.sync();
  }

  /// Legt `format.json` an, damit spätere Versionen erkennen, welchen Aufbau die Daten haben.
  Future<void> _writeFormatFile() async {
    final f = File(p.join(root.path, 'format.json'));
    if (await f.exists()) return;
    await _writeJson(f.path, {'format': dataFormat, 'app': appVersion});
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
  /// Erst alles einlesen, dann auf einmal austauschen: so sieht die Oberfläche nie halb leere Daten
  /// (vorher flackerte der Mini-Kalender beim Aktualisieren).
  Future<void> reload() async {
    final categories = <String, IdeaCategory>{};
    final entries = <String, Entry>{};
    final events = <String, CalEvent>{};
    final tagStyles = <String, TagStyle>{};
    final externalDone = <String, ExternalDone>{};
    final boards = <String, Board>{};
    await for (final f in Directory(p.join(root.path, 'categories')).list()) {
      final c = await _readJson(f, IdeaCategory.fromJson);
      if (c != null) categories[c.id] = c;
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
      entries[e.id] = e;
    }
    await for (final f in Directory(p.join(root.path, 'events')).list()) {
      final ev = await _readJson(f, CalEvent.fromJson);
      if (ev != null) events[ev.id] = ev;
    }
    final tagsDir = Directory(p.join(root.path, 'tags'));
    if (await tagsDir.exists()) {
      await for (final f in tagsDir.list()) {
        final t = await _readJson(f, TagStyle.fromJson);
        if (t != null) tagStyles[t.name] = t;
      }
    }
    final doneDir = Directory(p.join(root.path, 'done'));
    if (await doneDir.exists()) {
      await for (final f in doneDir.list()) {
        final d = await _readJson(f, ExternalDone.fromJson);
        if (d != null) externalDone[d.key] = d;
      }
    }
    _categories
      ..clear()
      ..addAll(categories);
    _entries
      ..clear()
      ..addAll(entries);
    _events
      ..clear()
      ..addAll(events);
    final boardsDir = Directory(p.join(root.path, 'boards'));
    if (await boardsDir.exists()) {
      await for (final f in boardsDir.list()) {
        final b = await _readJson(f, Board.fromJson);
        if (b != null) boards[b.id] = b;
      }
    }
    _tagStyles
      ..clear()
      ..addAll(tagStyles);
    // Ungespeicherte Storyboard-Änderungen bleiben erhalten (gespeichert wird beim Verlassen oder per Knopf).
    for (final id in _dirtyBoards) {
      final b = _boards[id];
      if (b != null) boards[id] = b;
    }
    _boards
      ..clear()
      ..addAll(boards);
    _externalDone
      ..clear()
      ..addAll(externalDone);
    formatTooNew = await readDataFormat(root.path) > dataFormat;
    await _mergeDuplicateCategories();
    notifyListeners();
  }

  /// Führt gleichnamige Kategorien zusammen (z. B. doppelte Standardkategorien nach dem Sync).
  /// Ideen der doppelten Kategorie wandern in die behaltene, die doppelte wird gelöscht.
  Future<void> _mergeDuplicateCategories() async {
    // Der Mini-Kalender liest nur und schreibt nie (sonst schreiben zwei Programme gleichzeitig).
    if (widgetMode) return;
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

  // ---- Backup und Export ----
  bool restoring = false;

  /// Während der Datenordner getauscht wird, darf nichts abgeglichen werden.
  bool swappingData = false;

  /// Speichert ein Backup des ganzen Datenordners nach [zipPath].
  Future<BackupInfo> backupTo(String zipPath) async {
    await commitBoards();
    return createBackup(root.path, zipPath);
  }

  /// Spielt ein Backup zurück. Vorher wird abgeglichen und der jetzige Stand automatisch gesichert,
  /// danach wird der zurückgespielte Stand in die Dropbox übernommen.
  Future<BackupInfo> restoreFrom(String zipPath) async {
    restoring = true;
    notifyListeners();
    try {
      await commitBoards();
      while (sync.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      // Erst abgleichen: dann ist Dropbox auf dem Stand dieses Geräts und das Backup gewinnt danach.
      if (sync.connected) await sync.sync();
      await autoBackups.create(root.path, 'Vor dem Zurückspielen eines Backups');
      final BackupInfo info;
      swappingData = true;
      try {
        info = await restoreBackup(root.path, zipPath);
        _dirtyBoards.clear();
        await reload();
        await _writeFormatFile();
      } finally {
        swappingData = false;
      }
      if (sync.connected) await sync.sync();
      return info;
    } finally {
      restoring = false;
      notifyListeners();
    }
  }

  /// Ideen für den Markdown-Export. Mit [byCategory] kommt jede Idee in den Ordner ihrer Kategorie.
  List<ExportItem> exportItems(List<Entry> list, {bool byCategory = false}) {
    final sorted = [...list]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final folders = <String>[];
    for (final e in sorted) {
      final name = safeFileName(e.title);
      folders.add(byCategory ? '${safeFileName(category(e.categoryId)?.name ?? 'Ohne Kategorie')}/$name' : name);
    }
    final unique = uniqueNames(folders);
    final titles = {for (final e in _entries.values) e.id: e.title.trim().isEmpty ? 'Ohne Titel' : e.title.trim()};
    return [
      for (var i = 0; i < sorted.length; i++)
        ExportItem(
          unique[i],
          entryToMarkdown(sorted[i], categoryName: category(sorted[i].categoryId)?.name, linkTitles: titles),
          {for (final f in sorted[i].files) f: filePath(sorted[i], f)},
        ),
    ];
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
    final color = tagColor(from);
    if (color != null) {
      if (tagColor(t) == null) await setTagColor(t, color);
      await setTagColor(from, null);
    }
    notifyListeners();
  }

  /// Entfernt einen Tag aus allen Ideen.
  Future<void> deleteTag(String tag) async {
    for (final e in entries.where((e) => e.tags.contains(tag)).toList()) {
      await removeTag(e, tag);
    }
    filter.tags.remove(tag);
    if (tagColor(tag) != null) await setTagColor(tag, null);
    notifyListeners();
  }

  // ---- Tag-Farben ----
  /// Gewählte Farbe eines Tags, null = Standard (neutral).
  int? tagColor(String tag) {
    final s = _tagStyles[tag];
    return s == null || s.deleted ? null : s.color;
  }

  /// Setzt die Farbe eines Tags; null entfernt sie wieder.
  Future<void> setTagColor(String tag, int? color) async {
    final name = normalizeTag(tag);
    if (name.isEmpty) return;
    final old = _tagStyles[name];
    if (color == null && (old == null || old.deleted)) return;
    final s = TagStyle(name: name, color: color ?? old!.color, deleted: color == null, extra: old?.extra);
    _tagStyles[name] = s;
    await _writeJson(p.join(root.path, 'tags', '${_fileKey(name)}.json'), s.toJson());
    _changed();
    notifyListeners();
  }

  /// Kurzer, dateinamentauglicher Schlüssel (Tags und iCal-UIDs können beliebige Zeichen enthalten).
  static String _fileKey(String s) => sha1.convert(utf8.encode(s)).toString();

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

  // ---- Storyboard ----
  List<Board> get boards => _boards.values.where((b) => !b.deleted).toList()
    ..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Board? board(String id) {
    final b = _boards[id];
    return b == null || b.deleted ? null : b;
  }

  String newId() => _uuid.v4();

  Future<Board> createBoard(String name, BoardTemplate template) async {
    final order = boards.isEmpty ? 0 : boards.map((b) => b.order).reduce((a, b) => a > b ? a : b) + 1;
    final b = Board(id: newId(), name: name.trim().isEmpty ? 'Neues Board' : name.trim(), order: order,
        groups: templateGroups(template, categoryColors, newId));
    await saveBoard(b);
    return b;
  }

  Future<void> saveBoard(Board b) async {
    b.updatedAt = DateTime.now();
    _boards[b.id] = b;
    _dirtyBoards.remove(b.id);
    await _writeJson(p.join(root.path, 'boards', '${b.id}.json'), b.toJson());
    _changed();
    notifyListeners();
  }

  /// Boards mit Änderungen, die noch nicht gespeichert sind.
  final Set<String> _dirtyBoards = {};
  bool get hasUnsavedBoards => _dirtyBoards.isNotEmpty;
  bool isBoardDirty(String id) => _dirtyBoards.contains(id);

  /// Merkt eine Änderung am Board nur vor: Gespeichert (und abgeglichen) wird erst beim Verlassen
  /// des Storyboards oder mit dem Speichern-Knopf.
  void touchBoard(Board b, {bool notify = false}) {
    _boards[b.id] = b;
    final first = _dirtyBoards.add(b.id);
    if (first || notify) notifyListeners();
  }

  /// Speichert alle vorgemerkten Board-Änderungen.
  Future<void> commitBoards() async {
    for (final id in _dirtyBoards.toList()) {
      final b = _boards[id];
      if (b == null) {
        _dirtyBoards.remove(id);
        continue;
      }
      await saveBoard(b);
    }
  }

  /// Löschen hinterlässt eine Markierung, damit der Abgleich es weitergibt.
  Future<void> deleteBoard(Board b) async {
    b.deleted = true;
    b.cards = [];
    b.groups = [];
    b.lines = [];
    await saveBoard(b);
  }

  /// Boards, auf denen eine Idee liegt (für den Rückverweis in der Idee).
  List<Board> boardsOfEntry(String entryId) =>
      boards.where((b) => b.cards.any((c) => c.kind == CardKind.idea && c.entryId == entryId)).toList();

  /// Macht aus einer Notizkarte eine Idee (erste Zeile = Titel, Rest = Text). Sie bleibt an ihrer Stelle.
  Future<Entry> convertNoteToIdea(Board b, BoardCard c, {String? categoryId}) async {
    final lines = c.text.trim().split('\n');
    final e = Entry(id: newId(), categoryId: categoryId ?? (category(defaultWorldbuildingId)?.id ?? categories.first.id),
        title: lines.first.trim(), text: lines.skip(1).join('\n').trim());
    await saveEntry(e);
    c.kind = CardKind.idea;
    c.entryId = e.id;
    c.text = '';
    touchBoard(b);
    notifyListeners();
    return e;
  }

  // ---- Erledigt ----
  Future<void> setEntryDone(Entry e, bool done) async {
    if (e.done == done) return;
    e.doneAt = done ? DateTime.now() : null;
    await saveEntry(e);
  }

  Future<void> setEventDone(CalEvent ev, bool done) async {
    if (ev.done == done) return;
    ev.doneAt = done ? DateTime.now() : null;
    await saveEvent(ev);
  }

  /// Hakt einen Kalender-Eintrag ab (Termin, Erinnerung/Idee oder Abo-Termin).
  Future<void> setItemDone(DayItem it, bool done) async {
    if (it.event != null) return setEventDone(it.event!, done);
    if (it.external != null) return setExternalDone(it.external!, done);
    if (it.entry != null) return setEntryDone(it.entry!, done);
  }

  bool isExternalDone(String key) => _externalDone[key]?.doneAt != null;

  Future<void> setExternalDone(ExternalEvent x, bool done) => setExternalDoneByKey(
      x.key, done, title: x.title, start: x.start, allDay: x.allDay, feedName: x.feed.name);

  Future<void> setExternalDoneByKey(String key, bool done,
      {String? title, DateTime? start, bool? allDay, String? feedName}) async {
    if (key.isEmpty || isExternalDone(key) == done) return;
    final old = _externalDone[key];
    final d = ExternalDone(
      key: key,
      title: title ?? old?.title ?? '',
      start: start ?? old?.start ?? DateTime.now(),
      allDay: allDay ?? old?.allDay ?? true,
      feedName: feedName ?? old?.feedName ?? '',
      doneAt: done ? DateTime.now() : null,
      extra: old?.extra,
    );
    _externalDone[key] = d;
    await _writeJson(p.join(root.path, 'done', '${_fileKey(key)}.json'), d.toJson());
    _changed();
    notifyListeners();
  }

  /// Alles Abgehakte, das zuletzt Erledigte zuerst.
  List<DoneItem> get doneItems {
    final out = <DoneItem>[
      for (final e in entries)
        if (e.doneAt != null) DoneItem(e.doneAt!, e.title.isEmpty ? 'Ohne Titel' : e.title, entry: e),
      for (final ev in events)
        if (ev.doneAt != null) DoneItem(ev.doneAt!, ev.title.isEmpty ? 'Termin' : ev.title, event: ev),
      for (final d in _externalDone.values)
        if (d.doneAt != null) DoneItem(d.doneAt!, d.title.isEmpty ? 'Termin' : d.title, external: d),
    ];
    out.sort((a, b) => b.doneAt.compareTo(a.doneAt));
    return out;
  }

  // ---- Feiertage ----
  final Map<int, List<Holiday>> _holidayCache = {};
  List<Holiday> holidays(int year) => _holidayCache.putIfAbsent(year, () => holidaysFor(year, bundesland));

  // ---- Kalender-Abos (iCal) ----
  /// Fester Dateiname je Adresse (String.hashCode kann sich zwischen Versionen ändern).
  String _cacheFile(IcsFeed f) => p.join(cacheDir.path, '${_fileKey(f.url)}.ics');

  /// Liest Einstellungen, Daten und abonnierte Kalender neu von der Platte (Mini-Kalender:
  /// die große App ändert sie nebenher).
  Future<void> reloadAll() async {
    await prefs.reload();
    themeModeNotifier.value = themeMode;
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

  /// So alt dürfen abonnierte Kalender werden, bevor sie automatisch neu geladen werden.
  static const feedMaxAge = Duration(minutes: 30);

  /// Wann die Kalender zuletzt geladen wurden (auch von der anderen App: Datum der Zwischenspeicher-Dateien).
  Future<DateTime?> _feedsLoadedAt() async {
    DateTime? oldest;
    for (final f in feeds) {
      final file = File(_cacheFile(f));
      if (!await file.exists()) return null;
      final m = await file.lastModified();
      if (oldest == null || m.isBefore(oldest)) oldest = m;
    }
    return oldest;
  }

  /// Lädt alle abonnierten Kalender neu. Fehler werden gemerkt, alte Daten bleiben.
  /// Mit [ifOlderThan] nur, wenn der letzte Stand älter ist (spart Internet).
  Future<void> refreshFeeds({Duration? ifOlderThan}) async {
    if (refreshing || feeds.isEmpty) return;
    if (ifOlderThan != null) {
      final at = await _feedsLoadedAt();
      if (at != null && DateTime.now().difference(at) < ifOlderThan) {
        // Andere App hat schon geladen: nur deren Stand übernehmen.
        if (lastFeedRefresh == null || at.isAfter(lastFeedRefresh!)) {
          lastFeedRefresh = at;
          await _loadFeedsFromCache();
        }
        return;
      }
    }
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
    // Zwischenspeicher abbestellter Kalender (und alte Dateinamen) aufräumen.
    try {
      final keep = {for (final f in feeds) p.basename(_cacheFile(f))};
      await for (final f in cacheDir.list()) {
        if (f is File && f.path.endsWith('.ics') && !keep.contains(p.basename(f.path))) await f.delete();
      }
    } catch (_) {}
    refreshing = false;
    notifyListeners();
  }

  // ---- Kalender-Abfrage ----
  /// Alle Kalender-Einträge nach Tag sortiert. Wird nur nach einer Änderung neu aufgebaut,
  /// statt für jeden angezeigten Tag alle Termine durchzugehen.
  Map<int, List<DayItem>>? _dayIndex;
  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  Map<int, List<DayItem>> _buildDayIndex() {
    final idx = <int, List<DayItem>>{};
    void add(DateTime d, DayItem it) => idx.putIfAbsent(_dayKey(d), () => []).add(it);
    for (final ev in events) {
      add(ev.start, DayItem(DayItemKind.event, ev.title, event: ev, time: ev.allDay ? null : ev.start, done: ev.done));
    }
    for (final ex in externalEvents) {
      final endDay = ex.allDay && ex.end != null ? ex.end!.subtract(const Duration(days: 1)) : ex.start;
      final item = DayItem(DayItemKind.external, ex.title,
          external: ex, time: ex.allDay ? null : ex.start, done: isExternalDone(ex.key));
      var d = DateTime(ex.start.year, ex.start.month, ex.start.day);
      final last = DateTime(endDay.year, endDay.month, endDay.day);
      for (var i = 0; i < 366 && !d.isAfter(last); i++) {
        add(d, item);
        d = DateTime(d.year, d.month, d.day + 1);
      }
    }
    final list = entries;
    for (final e in list) {
      if (e.reminderAt != null) {
        add(e.reminderAt!, DayItem(DayItemKind.reminder, e.title.isEmpty ? 'Ohne Titel' : e.title,
            entry: e, time: e.reminderAt, done: e.done));
      }
    }
    for (final e in list) {
      add(e.createdAt, DayItem(DayItemKind.idea, e.title.isEmpty ? 'Ohne Titel' : e.title, entry: e, done: e.done));
    }
    return idx;
  }

  List<DayItem> itemsOn(DateTime day) {
    final items = <DayItem>[
      for (final h in holidays(day.year))
        if (h.date.year == day.year && h.date.month == day.month && h.date.day == day.day)
          DayItem(DayItemKind.holiday, h.name, official: h.official),
    ];
    final idx = _dayIndex ??= _buildDayIndex();
    final rest = idx[_dayKey(day)];
    if (rest == null) return items;
    // Reihenfolge wie bisher: Termine, Abo-Termine, Erinnerungen, Ideen.
    for (final kind in const [DayItemKind.event, DayItemKind.external, DayItemKind.reminder, DayItemKind.idea]) {
      items.addAll(rest.where((it) => it.kind == kind));
    }
    return items;
  }
}

enum ThemeModeSetting { system, light, dark }

enum DayItemKind { holiday, event, external, reminder, idea }

class DayItem {
  DayItem(this.kind, this.label,
      {this.entry, this.event, this.external, this.time, this.official = true, this.done = false});
  final DayItemKind kind;
  final String label;
  final Entry? entry;
  final CalEvent? event;
  final ExternalEvent? external;
  final DateTime? time;
  final bool official;

  /// Abgehakt (Feiertage können nicht erledigt werden).
  final bool done;

  /// Kann abgehakt werden: eigene Termine, Erinnerungen/Ideen und Abo-Termine mit iCal-UID.
  bool get checkable => switch (kind) {
        DayItemKind.holiday => false,
        DayItemKind.external => external!.key.isNotEmpty,
        _ => true,
      };
}

/// Eintrag der Übersicht „Erledigt“.
class DoneItem {
  DoneItem(this.doneAt, this.label, {this.entry, this.event, this.external});
  final DateTime doneAt;
  final String label;
  final Entry? entry;
  final CalEvent? event;
  final ExternalDone? external;
}
