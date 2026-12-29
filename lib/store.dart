import 'dart:async';
import 'dart:math';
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
import 'board_merge.dart';
import 'board_transfer.dart';
import 'category_merge.dart';
import 'export.dart';
import 'entry_filter.dart';
import 'holiday_region.dart';
import 'holidays.dart';
import 'ics.dart';
import 'models.dart';
import 'storyboard_model.dart';
import 'worldbuilding.dart';
import 'sync/process_locks.dart';
import 'sync/sync_service.dart';
import 'errors.dart';
import 'i18n.dart';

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
///   `boards/<id>.json`   (Storyboards und Beziehungsnetze)
///   `worlds/<id>.json`   (Welten, ab 1.20.0)
///   `types/<id>.json`    (eigene oder geänderte Ideen-Typen, ab 1.20.0)
///   `maps/<id>.json`     (Landkarten, Bild in `maps/<id>/`, ab 1.21.0)
/// Qualität beim Bewegen im Storyboard: schnell (kleines Bild), normal, scharf (volle Bildschirmauflösung).
enum BoardQuality { fast, normal, sharp }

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
  final Map<String, World> _worlds = {};
  final Map<String, EntryType> _typeFiles = {};
  final Map<String, WorldMap> _maps = {};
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
    _seriesMonths.clear();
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
    return allCategories.first.id;
  }

  set quickNoteCategoryId(String id) {
    prefs.setString('quickNoteCategory', id);
    notifyListeners();
  }

  /// Neu angelegte Ideen am Anlegetag im Kalender zeigen (seit 1.11.0 standardmäßig aus;
  /// verknüpfte Ideen sieht man weiterhin am Termin).
  /// Storyboard: Qualität des Bildes, das beim Verschieben/Zoomen statt des Boards bewegt wird.
  BoardQuality get boardQuality => BoardQuality.values.asNameMap()[prefs.getString('boardQuality')] ?? BoardQuality.sharp;
  set boardQuality(BoardQuality v) {
    prefs.setString('boardQuality', v.name);
    notifyListeners();
  }

  bool get showIdeasInCalendar => prefs.getBool('showIdeasInCalendar') ?? false;
  set showIdeasInCalendar(bool v) {
    prefs.setBool('showIdeasInCalendar', v);
    notifyListeners();
  }

  /// Linux: eigene Termine in eine Datei schreiben, die der KDE-Kalender liest (siehe calendar_file.dart).
  bool get calendarFile => prefs.getBool('calendarFile') ?? false;
  set calendarFile(bool v) {
    prefs.setBool('calendarFile', v);
    notifyListeners();
  }

  /// Woher die Feiertage kommen (siehe [HolidayRegion]). Ältere Versionen speicherten nur das Bundesland.
  HolidayRegion get holidayRegion {
    final s = prefs.getString('holidayRegion');
    if (s != null) return HolidayRegion.parse(s);
    final old = prefs.getString('bundesland');
    if (old != null) return HolidayRegion.parse('DE-$old');
    return HolidayRegion.parse(HolidayRegion.defaultFor(country: I18n.systemCountry, language: I18n.lang));
  }

  set holidayRegion(HolidayRegion r) {
    prefs.setString('holidayRegion', r.toString());
    _holidayCache.clear();
    holidayError = null;
    notifyListeners();
  }

  /// Fehler beim Laden von OpenHolidays (z. B. offline beim ersten Mal).
  String? holidayError;
  late final OpenHolidaysClient openHolidays = OpenHolidaysClient(cacheDir);

  List<IcsFeed> get feeds {
    final raw = prefs.getString('feeds');
    if (raw == null) return [];
    return (jsonDecode(raw) as List).map((e) => IcsFeed.fromJson(e as Map<String, dynamic>)).toList();
  }

  set feeds(List<IcsFeed> f) {
    prefs.setString('feeds', jsonEncode(f.map((e) => e.toJson()).toList()));
    // Termine entfernter Abos verschwinden sofort; Name, Farbe und Erinnerung gelten gleich mit.
    final byUrl = {for (final x in f) x.url: x};
    externalEvents = [
      for (final e in externalEvents)
        if (byUrl[e.feed.url] case final feed?) e..feed = feed,
    ];
    if (f.isEmpty) feedError = null;
    notifyListeners();
  }

  /// Filter der Pinnwand. Die Sortierung merkt sich jedes Gerät, die übrigen Filter gelten bis zum Neustart.
  late final EntryFilter filter = EntryFilter(
    sort: _initialSort(),
    anyTag: prefs.getBool('tagFilterAny') ?? false,
  );

  /// Standard ist „Nach Kategorie“ (seit v1.17.0; frühere Einstellung wird einmal darauf umgestellt).
  EntrySort _initialSort() {
    if (prefs.getBool('entrySortV2') != true) {
      prefs.setBool('entrySortV2', true);
      prefs.setString('entrySort', EntrySort.category.name);
      return EntrySort.category;
    }
    return EntrySort.values.asNameMap()[prefs.getString('entrySort')] ?? EntrySort.category;
  }

  void updateFilter(void Function(EntryFilter f) change) {
    change(filter);
    prefs.setString('entrySort', filter.sort.name);
    prefs.setBool('tagFilterAny', filter.anyTag);
    notifyListeners();
  }

  /// Eigene Reihenfolge der Pinnwand (wird mit abgeglichen, damit sie auf allen Geräten gleich ist).
  File get _orderFile => File(p.join(root.path, 'pinwand.json'));

  Future<void> _loadManualOrder() async {
    final f = _orderFile;
    var order = <String>[];
    if (await f.exists()) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        order = [for (final x in (j['order'] as List? ?? const [])) if (x is String) x];
      } catch (_) {}
    }
    filter.manualOrder = order;
  }

  /// Karte [moved] auf der Pinnwand an die Stelle von [target] ziehen. Schaltet auf „Eigene Reihenfolge“;
  /// Ausgangspunkt ist die Reihenfolge, die gerade zu sehen war.
  Future<void> moveEntry(String moved, String target) async {
    final base = EntryFilter(sort: filter.sort)..manualOrder = filter.manualOrder;
    final current = base.apply(entries).map((e) => e.id).toList();
    final next = reorderIds(current, moved, target);
    filter.sort = EntrySort.manual;
    filter.manualOrder = next;
    await prefs.setString('entrySort', filter.sort.name);
    await _writeJson(_orderFile.path, {'updatedAt': DateTime.now().toUtc().toIso8601String(), 'order': next});
    _changed();
    notifyListeners();
  }

  /// Läuft als Mini-Kalender auf dem Desktop: schreibt selbst nichts. Abgleichen tut er nur, solange
  /// die große App zu ist (siehe [syncFromWidget]).
  bool widgetMode = false;

  /// Mini-Kalender: mit Dropbox abgleichen, aber nur wenn die große App nicht läuft (z. B. direkt nach
  /// dem Anmelden, wenn nur der Mini-Kalender automatisch startet). Sonst gleicht die große App ab und
  /// der Mini-Kalender liest ihre Änderungen wie bisher ein.
  Future<bool> syncFromWidget() async {
    if (!widgetMode) return false;
    final lock = await ProcessLocks.tryLock(ProcessLocks.syncLock);
    if (lock == null) return false;
    try {
      if (await ProcessLocks.mainAppRunning()) return false;
      // Einstellungen und Schlüssel frisch lesen: Die große App kann sie geändert haben, und alte
      // Werte dürfen beim Speichern (z. B. Zeitpunkt des Abgleichs) nichts überschreiben.
      await prefs.reload();
      if (!sync.connected || !sync.autoSync) return false;
      // Datenordner inzwischen woanders (in der großen App gewählt): hier nichts tun.
      if ((await _dataFolder()).path != root.path) return false;
      // Die große App legt die Ordner-Kennung an; ohne sie gleicht der Mini-Kalender nicht ab.
      await _readFolderId();
      await sync.reloadKey();
      return await sync.sync();
    } catch (e) {
      debugPrint('Abgleich im Mini-Kalender fehlgeschlagen: $e');
      return false;
    } finally {
      await ProcessLocks.release(lock);
    }
  }

  bool _initDone = false;

  /// Name des Datenordners. Fest, nicht übersetzt: Ein anderer Name (Sprache, Umbenennung der App)
  /// hieße ein anderer, leerer Ordner.
  static const dataFolderName = 'Ideenablage';

  /// Unterordner des Datenordners (werden beim Öffnen angelegt).
  static const dataSubfolders = ['categories', 'entries', 'events', 'tags', 'done', 'boards', 'worlds', 'types', 'maps'];

  /// Versteckte Datei mit der Kennung des Datenordners (wird nicht abgeglichen und nicht gesichert).
  static const folderIdFileName = '.ordner-id';

  /// Kennung dieses Datenordners. Der Abgleich merkt sich, mit welchem Ordner er zuletzt gearbeitet hat.
  /// Passt sie nicht (Ordner neu, ersetzt oder woanders), gilt der Ordner als neues Gerät: Dann wird
  /// alles aus Dropbox geholt und dort nichts gelöscht. null: noch keine (Mini-Kalender legt keine an).
  String? folderId;

  /// Der Ordner hatte schon Daten, aber noch keine Kennung (von einer älteren App-Version).
  /// Dann darf der Abgleich ihn als den bisherigen Ordner übernehmen.
  bool folderIdLegacy = false;

  /// Der Datenordner fehlt oder ist leer, obwohl die App hier schon benutzt wurde. Die App fragt dann,
  /// statt still neu anzufangen (sonst hielte der Abgleich alles für gelöscht).
  final dataFolderMissing = ValueNotifier<bool>(false);

  /// Vom Nutzer gewählter Datenordner (nach „Ordner suchen“), sonst der Standardordner.
  Future<Directory> _dataFolder() async {
    final custom = prefs.getString('dataFolder');
    if (custom != null && custom.isNotEmpty) return Directory(custom);
    return Directory(p.join(await _documentsPath(), dataFolderName));
  }

  /// Liegen in [dir] Daten der App (Kategorien, Ideen, Termine oder Boards)?
  static Future<bool> hasData(Directory dir) async {
    for (final d in ['categories', 'entries', 'events', 'boards']) {
      final sub = Directory(p.join(dir.path, d));
      try {
        if (await sub.exists() && !await sub.list().isEmpty) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> init({bool widgetMode = false}) async {
    this.widgetMode = widgetMode;
    prefs = await SharedPreferences.getInstance();
    root = await _dataFolder();
    final support = (await getApplicationSupportDirectory()).path;
    cacheDir = Directory(p.join(support, 'ics_cache'));
    autoBackups = AutoBackups(Directory(p.join(support, 'backups')));
    await cacheDir.create(recursive: true);
    sync = SyncService(this)..addListener(notifyListeners);
    // Schon benutzt (eine Version lief hier), aber keine Daten mehr da: erst fragen.
    if (!widgetMode && prefs.getString('lastAppVersion') != null && !await hasData(root)) {
      dataFolderMissing.value = true;
      _initDone = true;
      return;
    }
    await _openFolder();
  }

  /// Öffnet den Datenordner [root]: Kennung, Grundordner, Daten einlesen, Abgleich starten.
  Future<void> _openFolder() async {
    if (!widgetMode) await _ensureFolderId();
    for (final d in dataSubfolders) {
      await Directory(p.join(root.path, d)).create(recursive: true);
    }
    if (widgetMode) await _readFolderId();
    if (!widgetMode) await repairAttachmentNames(root);
    await reload();
    if (!widgetMode) await restoreBoardRecovery();
    if (_categories.isEmpty && !widgetMode) {
      await saveCategory(IdeaCategory(id: defaultWorldbuildingId, name: tr('Worldbuilding'), color: categoryColors[0], order: 0));
      await saveCategory(IdeaCategory(id: defaultInspirationId, name: tr('Inspiration'), color: categoryColors[3], order: 1));
    }
    await _loadFeedsFromCache();
    // Der Mini-Kalender lädt nur, wenn die große App nicht kürzlich geladen hat.
    unawaited(refreshFeeds(ifOlderThan: widgetMode ? feedMaxAge : null));
    _initDone = true;
    if (widgetMode) return;
    await _writeFormatFile();
    _syncReady = true;
    unawaited(_startup());
  }

  File get _folderIdFile => File(p.join(root.path, folderIdFileName));

  Future<void> _readFolderId() async {
    try {
      final id = (await _folderIdFile.readAsString()).trim();
      folderId = id.isEmpty ? null : id;
    } catch (_) {
      folderId = null;
    }
  }

  /// Liest die Kennung des Datenordners oder legt eine an (vor allem anderen, was dort geschrieben wird).
  Future<void> _ensureFolderId() async {
    await _readFolderId();
    if (folderId != null) return;
    folderIdLegacy = await hasData(root);
    folderId = _uuid.v4();
    await _writeFolderId();
  }

  /// Schreibt die Kennung (wieder) in den Ordner, z. B. nachdem er ausgetauscht wurde.
  Future<void> _writeFolderId() async {
    final id = folderId;
    if (id == null) return;
    await root.create(recursive: true);
    final tmp = File('${_folderIdFile.path}.tmp');
    await tmp.writeAsString(id);
    await tmp.rename(_folderIdFile.path);
  }

  /// Antwort auf die Frage „Datenordner nicht gefunden“: [path] ist ein vom Nutzer gesuchter Ordner
  /// mit Daten; ohne [path] wird der Standardordner neu angelegt (und, falls verbunden, aus Dropbox gefüllt).
  Future<void> resolveMissingFolder({String? path}) async {
    if (!dataFolderMissing.value) return;
    if (path != null) {
      await prefs.setString('dataFolder', path);
    } else {
      await prefs.remove('dataFolder');
    }
    root = await _dataFolder();
    await _openFolder();
    dataFolderMissing.value = false;
    notifyListeners();
  }

  /// Nach einem App-Update erst ein automatisches Backup, dann der erste Abgleich.
  Future<void> _startup() async {
    final last = prefs.getString('lastAppVersion');
    if (last != appVersion) {
      if (_entries.isNotEmpty) {
        try {
          await autoBackups.create(root.path, last == null ? tr('Erster Start mit Version {appVersion}', {'appVersion': appVersion}) : tr('Update {last} → {appVersion}', {'last': last, 'appVersion': appVersion}));
        } catch (e) {
          debugPrint('Automatisches Backup fehlgeschlagen: $e');
        }
      }
      await prefs.setString('lastAppVersion', appVersion);
    }
    if (sync.connected && sync.autoSync) await sync.sync();
  }

  /// Legt `format.json` an, damit spätere Versionen erkennen, welchen Aufbau die Daten haben.
  Future<void> _writeFormatFile() => raiseDataFormat(plainDataFormat);

  /// Setzt die Formatnummer hoch (nie herunter): dann gleichen ältere App-Versionen nicht mehr ab
  /// und können nichts kaputt machen, was sie nicht verstehen.
  Future<void> raiseDataFormat(int format) async {
    final f = File(p.join(root.path, 'format.json'));
    if (await f.exists() && await readDataFormat(root.path) >= format) return;
    await _writeJson(f.path, {'format': format, 'app': appVersion});
  }

  /// Dokumente-Ordner; unter Linux ohne xdg-user-dirs fällt er auf ~/Documents zurück, unter Windows der Benutzerordner.
  Future<String> _documentsPath() async {
    // Windows: „Dokumente“ liegt oft in OneDrive. Dann glichen OneDrive und Dropbox dieselben Dateien ab,
    // deshalb liegt der Ordner dort direkt im Benutzerordner (C:\Users\<Name>\Ideenablage).
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'];
      if (home != null && home.isNotEmpty) return home;
    }
    try {
      return (await getApplicationDocumentsDirectory()).path;
    } catch (_) {
      final home = Platform.environment['HOME'];
      if (home != null) return p.join(home, 'Documents');
      return (await getApplicationSupportDirectory()).path;
    }
  }

  /// Inhalt eines Unterordners; fehlt er (z. B. Mini-Kalender vor dem ersten Start der großen App), leer.
  Stream<FileSystemEntity> _listIfExists(String name) async* {
    final d = Directory(p.join(root.path, name));
    if (await d.exists()) yield* d.list();
  }

  /// Wie oft die Daten schon von der Platte gelesen wurden (die Hintergrundprüfung erkennt daran,
  /// ob ihr Abgleich etwas geholt hat).
  int loadCount = 0;

  /// Liest alle Daten neu von der Platte (z. B. nach dem Sync).
  /// Erst alles einlesen, dann auf einmal austauschen: so sieht die Oberfläche nie halb leere Daten
  /// (vorher flackerte der Mini-Kalender beim Aktualisieren).
  Future<void> reload() async {
    loadCount++;
    final seen = _jsonSeen = <String>{};
    try {
      await _reload();
    } finally {
      if (identical(_jsonSeen, seen)) {
        _jsonCache.removeWhere((k, _) => !seen.contains(k));
        _jsonSeen = null;
      }
    }
  }

  Future<void> _reload() async {
    final categories = <String, IdeaCategory>{};
    final entries = <String, Entry>{};
    final events = <String, CalEvent>{};
    final tagStyles = <String, TagStyle>{};
    final externalDone = <String, ExternalDone>{};
    final boards = <String, Board>{};
    final worlds = <String, World>{};
    final types = <String, EntryType>{};
    final maps = <String, WorldMap>{};
    await for (final f in _listIfExists('maps')) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      final m = await _readJson(f, WorldMap.fromJson);
      if (m != null) maps[m.id] = m;
    }
    await for (final f in _listIfExists('worlds')) {
      final w = await _readJson(f, World.fromJson);
      if (w != null) worlds[w.id] = w;
    }
    await for (final f in _listIfExists('types')) {
      final t = await _readJson(f, EntryType.fromJson);
      if (t != null) types[t.id] = t;
    }
    await for (final f in _listIfExists('categories')) {
      final c = await _readJson(f, IdeaCategory.fromJson);
      if (c != null) categories[c.id] = c;
    }
    await for (final d in _listIfExists('entries')) {
      if (d is! Directory) continue;
      final e = await _readJson(File(p.join(d.path, 'entry.json')), Entry.fromJson);
      if (e == null) continue;
      final filesDir = Directory(p.join(d.path, 'files'));
      if (await filesDir.exists()) {
        e.files = await filesDir
            .list()
            .where((f) => f is File)
            .map((f) => p.basename(f.path))
            .where((n) => !isUnsyncedName(n))
            .toList()
          ..sort();
      }
      entries[e.id] = e;
    }
    await for (final f in _listIfExists('events')) {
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
    _boards
      ..clear()
      ..addAll(_mergeLoadedBoards(boards));
    _externalDone
      ..clear()
      ..addAll(externalDone);
    _worlds
      ..clear()
      ..addAll(worlds);
    final mergedMaps = _mergeLoadedMaps(maps);
    _maps
      ..clear()
      ..addAll(mergedMaps);
    _typeFiles
      ..clear()
      ..addAll(types);
    _nameMatchers.clear();
    await _loadManualOrder();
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

  /// Zuletzt gelesene JSON-Dateien: Pfad → (Größe, Änderungszeit, Inhalt). Beim Neu-Einlesen (z. B. nach
  /// einem Abgleich) werden nur Dateien wirklich gelesen, die sich seitdem geändert haben.
  final Map<String, (int, int, Map<String, dynamic>)> _jsonCache = {};

  /// Pfade, die beim laufenden [reload] gelesen wurden (danach fliegt der Rest aus [_jsonCache]).
  Set<String>? _jsonSeen;

  Future<T?> _readJson<T>(FileSystemEntity f, T Function(Map<String, dynamic>) parse) async {
    if (f is! File || !f.path.endsWith('.json')) return null;
    try {
      final stat = await f.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      _jsonSeen?.add(f.path);
      final size = stat.size, mtime = stat.modified.microsecondsSinceEpoch;
      final hit = _jsonCache[f.path];
      Map<String, dynamic> json;
      if (hit != null && hit.$1 == size && hit.$2 == mtime) {
        json = deepCopyJson(hit.$3);
      } else {
        json = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        _jsonCache[f.path] = (size, mtime, deepCopyJson(json));
      }
      return parse(json);
    } catch (e) {
      _jsonCache.remove(f.path);
      debugPrint('Kann ${f.path} nicht lesen: $e');
      return null;
    }
  }

  /// Laufendes Schreiben je Datei. Zwei Speicherungen derselben Datei kommen nacheinander dran, sonst
  /// nähme die eine der anderen die Zwischendatei weg.
  final Map<String, Future<void>> _writing = {};

  Future<void> _writeJson(String path, Map<String, dynamic> json) {
    final text = const JsonEncoder.withIndent('  ').convert(json);
    final before = _writing[path];
    late final Future<void> run;
    run = () async {
      try {
        await before;
      } catch (_) {}
      try {
        _jsonCache.remove(path);
        final f = File(path);
        await f.parent.create(recursive: true);
        final tmp = File('$path.tmp');
        await tmp.writeAsString(text);
        await tmp.rename(path);
        _jsonCache.remove(path);
      } finally {
        if (identical(_writing[path], run)) _writing.remove(path);
      }
    }();
    return _writing[path] = run;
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
      await autoBackups.create(root.path, tr('Vor dem Zurückspielen eines Backups'));
      final BackupInfo info;
      swappingData = true;
      try {
        info = await restoreBackup(root.path, zipPath);
        // Das Backup bringt keine Ordner-Kennung mit: dieselbe wie vorher, damit es „hier“ bleibt
        // und der folgende Abgleich den zurückgespielten Stand übernimmt.
        await _writeFolderId();
        _dirtyBoards.clear();
        _dirtyMaps.clear();
        await _dropAllRecovery();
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

  /// Erstes Verbinden mit Dropbox, „nur Dropbox übernehmen“: Die Daten dieses Geräts kommen in ein
  /// automatisches Backup und werden dann entfernt; der folgende Abgleich lädt alles aus Dropbox.
  Future<void> replaceWithDropbox() async {
    await commitEdits();
    while (sync.syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await autoBackups.create(root.path, tr('Vor dem ersten Dropbox-Abgleich'));
    swappingData = true;
    try {
      await for (final f in root.list(followLinks: false)) {
        await f.delete(recursive: true);
      }
      await _writeFolderId();
      for (final d in dataSubfolders) {
        await Directory(p.join(root.path, d)).create(recursive: true);
      }
      _dirtyBoards.clear();
      _dirtyMaps.clear();
      await _dropAllRecovery();
      await reload();
    } finally {
      swappingData = false;
    }
    await sync.sync();
  }

  /// Hat dieses Gerät eigene Inhalte (Ideen, Termine oder Boards)?
  bool get hasOwnContent => entries.isNotEmpty || events.isNotEmpty || allBoards.isNotEmpty;

  /// Ideen für den Markdown-Export. Mit [byCategory] kommt jede Idee in den Ordner ihrer Kategorie.
  List<ExportItem> exportItems(List<Entry> list, {bool byCategory = false}) {
    final sorted = [...list]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final folders = <String>[];
    for (final e in sorted) {
      final name = safeFileName(e.title);
      folders.add(byCategory ? '${safeFileName(category(e.categoryId)?.name ?? 'Ohne Kategorie')}/$name' : name);
    }
    final unique = uniqueNames(folders);
    final titles = {for (final e in _entries.values) e.id: e.title.trim().isEmpty ? tr('Ohne Titel') : e.title.trim()};
    return [
      for (var i = 0; i < sorted.length; i++)
        ExportItem(
          unique[i],
          entryToMarkdown(sorted[i], categoryName: category(sorted[i].categoryId)?.name, linkTitles: titles,
              type: typeOf(sorted[i]),
              world: world(worldOfEntry(sorted[i])),
              relations: [for (final r in relationsOf(sorted[i])) '${r.label}: ${r.other.title}']),
          {for (final f in sorted[i].files) f: filePath(sorted[i], f)},
        ),
    ];
  }

  // ---- Kategorien ----
  /// Alle Kategorien aller Welten.
  List<IdeaCategory> get allCategories =>
      _categories.values.where((c) => !c.deleted).toList()..sort((a, b) => a.order.compareTo(b.order));

  /// Kategorien der gewählten Welt.
  List<IdeaCategory> get categories => categoriesIn(currentWorldId);

  List<IdeaCategory> categoriesIn(String worldId) => allCategories.where((c) => categoryWorld(c) == worldId).toList();

  /// Welt einer Kategorie. Gibt es ihre Welt hier nicht (gelöscht oder noch nicht abgeglichen),
  /// gehört sie zur ersten Welt, damit sie samt Ideen sichtbar bleibt.
  String categoryWorld(IdeaCategory? c) {
    final w = worldOfCategory(c);
    return world(w) != null ? w : defaultWorldId;
  }

  IdeaCategory? category(String id) {
    final c = _categories[id];
    return c == null || c.deleted ? null : c;
  }

  Future<IdeaCategory> addCategory(String name, int color, {String? worldId}) async {
    final world = worldId ?? currentWorldId;
    // Gibt es den Namen in dieser Welt schon, wird keine zweite Kategorie angelegt.
    for (final c in categoriesIn(world)) {
      if (normalizeCategoryName(c.name) == normalizeCategoryName(name)) return c;
    }
    final all = allCategories;
    final order = all.isEmpty ? 0 : all.map((c) => c.order).reduce(max) + 1;
    final c = IdeaCategory(id: _uuid.v4(), name: name, color: color, order: order);
    setWorldOfCategory(c, world);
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

  /// Neue Reihenfolge der Kategorien (IDs von oben nach unten).
  Future<void> reorderCategories(List<String> ids) async {
    final changed = <IdeaCategory>[];
    for (final (i, id) in ids.indexed) {
      final c = _categories[id];
      if (c == null || c.order == i) continue;
      c.order = i;
      changed.add(c);
    }
    notifyListeners();
    for (final c in changed) {
      await saveCategory(c);
    }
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


  // ---- Welten ----
  /// Gewählte Welt (pro Gerät).
  String get currentWorldId {
    final id = prefs.getString('currentWorld');
    if (id != null && world(id) != null) return id;
    return defaultWorldId;
  }

  set currentWorldId(String id) {
    prefs.setString('currentWorld', id);
    notifyListeners();
  }

  World get currentWorld => world(currentWorldId) ?? World.standard();

  /// Alle Welten; die erste gibt es immer (auch ohne Datei).
  List<World> get worlds {
    final list = _worlds.values.where((w) => !w.deleted).toList();
    if (!list.any((w) => w.id == defaultWorldId)) list.add(World.standard());
    list.sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  World? world(String id) {
    final w = _worlds[id];
    if (w != null) return w.deleted ? null : w;
    return id == defaultWorldId ? World.standard() : null;
  }

  /// Gibt es mehr als eine Welt? (Sonst zeigt die App keine Weltnamen an.)
  bool get hasSeveralWorlds => worlds.length > 1;

  String worldOfEntry(Entry e) => categoryWorld(_categories[e.categoryId]);

  String boardWorld(Board b) {
    final w = b.extra['worldId'];
    return w is String && w.isNotEmpty && world(w) != null ? w : defaultWorldId;
  }

  /// Ideen einer Welt (Standard: der gewählten).
  List<Entry> worldEntries([String? worldId]) {
    final w = worldId ?? currentWorldId;
    return entries.where((e) => worldOfEntry(e) == w).toList();
  }

  Future<void> saveWorld(World w) async {
    w.updatedAt = DateTime.now();
    _worlds[w.id] = w;
    await _writeJson(p.join(root.path, 'worlds', '${w.id}.json'), w.toJson());
    _changed();
    notifyListeners();
  }

  /// Neue Welt mit einer ersten Kategorie, damit gleich Ideen hineinpassen.
  Future<World> addWorld(String name, int color) async {
    final order = worlds.map((w) => w.order).reduce(max) + 1;
    final w = World(id: _uuid.v4(), name: name.trim().isEmpty ? tr('Neue Welt') : name.trim(), color: color, order: order);
    await saveWorld(w);
    await addCategory(tr('Ideen'), categoryColors[order % categoryColors.length], worldId: w.id);
    return w;
  }

  /// Löscht eine Welt. Ihre Kategorien (mit allen Ideen) und Boards wandern in die erste Welt.
  Future<void> deleteWorld(World w) async {
    if (w.id == defaultWorldId) return;
    // Wie beim Umziehen: gleichnamige Kategorien bekommen eine Nummer, sonst würden sie beim
    // nächsten Start still zusammengelegt.
    for (final c in categoriesIn(w.id)) {
      await moveCategoryToWorld(c, defaultWorldId);
    }
    for (final b in allBoards.where((b) => boardWorld(b) == w.id)) {
      b.extra.remove('worldId');
      await saveBoard(b);
    }
    w.deleted = true;
    await saveWorld(w);
    if (prefs.getString('currentWorld') == w.id) await prefs.remove('currentWorld');
    notifyListeners();
  }

  /// Schiebt eine Kategorie mit allen Ideen in eine andere Welt.
  Future<void> moveCategoryToWorld(IdeaCategory c, String worldId) async {
    if (categoryWorld(c) == worldId) return;
    // Gleichnamige Kategorie in der Zielwelt: Namen leicht ändern, sonst würden beide zusammengelegt.
    final taken = categoriesIn(worldId).map((x) => normalizeCategoryName(x.name)).toSet();
    var name = c.name;
    for (var i = 2; taken.contains(normalizeCategoryName(name)); i++) {
      name = '${c.name} $i';
    }
    final from = categoryWorld(c);
    c.name = name;
    setWorldOfCategory(c, worldId);
    await saveCategory(c);
    await _carryEras(from, worldId, _entries.values.where((e) => !e.deleted && e.categoryId == c.id));
  }

  /// Zeitalter, die die Weltdaten von [moved] benutzen, in die Zielwelt übernehmen
  /// (gleiche Kennung), damit „245 n. F.“ nach dem Umziehen nicht zu „Jahr 245“ wird.
  Future<void> _carryEras(String fromId, String toId, Iterable<Entry> moved) async {
    final from = world(fromId), to = world(toId);
    if (from == null || to == null || fromId == toId) return;
    final used = <String>{
      for (final e in moved)
        if (typeOf(e) case final t?)
          for (final f in t.fields)
            if (f.kind == FieldKind.worldDate)
              if (WorldDate.parse(e.fieldText(f.id)) case final d?) d.eraId,
    };
    final have = {for (final e in to.eras) e.id};
    final add = [for (final e in from.eras) if (used.contains(e.id) && !have.contains(e.id)) e];
    if (add.isEmpty) return;
    to.eras = [...to.eras, ...add];
    await saveWorld(to);
  }

  /// Kategorie für neue Ideen in Welt [worldId]: die Schnell-Notiz-Kategorie, wenn sie in dieser Welt liegt,
  /// sonst die erste Kategorie der Welt. Hat die Welt keine, wird „Ideen“ angelegt.
  Future<String> newIdeaCategoryIn(String worldId) async {
    final quick = quickNoteCategoryId;
    if (categoryWorld(category(quick)) == worldId) return quick;
    final cats = categoriesIn(worldId);
    if (cats.isNotEmpty) return cats.first.id;
    return (await addCategory(tr('Ideen'), categoryColors.first, worldId: worldId)).id;
  }

  // ---- Ideen-Typen ----
  /// Alle Typen: die Standard-Typen (ggf. geändert) und eigene, sortiert.
  List<EntryType> get types {
    final out = <EntryType>[];
    // Eigene Typen, die es inzwischen als Standard-Typ gibt (z. B. selbst angelegte „Kultur“):
    // Dann bleibt der eigene, damit seine Werte passen, und der Standard-Typ erscheint nicht doppelt.
    final ownNames = {
      for (final t in _typeFiles.values)
        if (!t.deleted && !t.isBuiltIn) t.name.trim().toLowerCase(),
    };
    for (final t in builtInTypes()) {
      final f = _typeFiles[t.id];
      if (f == null) {
        if (_sameAsOwn(t, ownNames)) continue;
        out.add(t);
      } else if (!f.deleted) {
        out.add(f);
      }
    }
    out.addAll(_typeFiles.values.where((t) => !t.deleted && !t.isBuiltIn));
    out.sort((a, b) => a.order.compareTo(b.order));
    return out;
  }

  /// Heißt ein eigener Typ wie dieser Standard-Typ (deutsch oder englisch)?
  static bool _sameAsOwn(EntryType builtIn, Set<String> ownNames) {
    final names = {builtIn.name.toLowerCase(), ...?_builtInAliases[builtIn.id]};
    return names.any(ownNames.contains);
  }

  static const _builtInAliases = {
    'kultur': {'kultur', 'culture'},
  };

  EntryType? type(String? id) {
    if (id == null) return null;
    for (final t in types) {
      if (t.id == id) return t;
    }
    return null;
  }

  EntryType? typeOf(Entry e) => type(e.typeId);

  Future<void> saveType(EntryType t) async {
    t.updatedAt = DateTime.now();
    _typeFiles[t.id] = t;
    await _writeJson(p.join(root.path, 'types', '${t.id}.json'), t.toJson());
    _changed();
    notifyListeners();
  }

  /// Neuer eigener Typ (Kopie der Felder von [from], falls angegeben).
  Future<EntryType> addType(String name, int color, {EntryType? from}) async {
    final order = types.isEmpty ? 0 : types.map((t) => t.order).reduce(max) + 1;
    final t = EntryType(id: _uuid.v4(), name: name.trim().isEmpty ? tr('Neuer Typ') : name.trim(), color: color, order: order,
        icon: from?.icon ?? 'star', fields: [for (final f in from?.fields ?? <TypeField>[]) f.copy()]);
    await saveType(t);
    return t;
  }

  /// Typ löschen: Ideen behalten ihre Werte, zeigen den Steckbrief aber nicht mehr.
  Future<void> deleteType(EntryType t) async {
    final copy = t.copy()..deleted = true;
    await saveType(copy);
  }

  /// Standard-Typ wieder wie ausgeliefert (eigene Änderungen verwerfen).
  Future<void> resetType(String id) async {
    final f = _typeFiles[id];
    if (f == null) return;
    final builtIn = builtInTypes().firstWhere((t) => t.id == id);
    builtIn.updatedAt = DateTime.now();
    await saveType(builtIn);
  }

  /// Anzahl Ideen je Typ in einer Welt.
  Map<String, int> typeCounts([String? worldId]) {
    final out = <String, int>{};
    for (final e in worldEntries(worldId)) {
      final t = e.typeId;
      if (t != null && type(t) != null) out[t] = (out[t] ?? 0) + 1;
    }
    return out;
  }

  // ---- Beziehungen ----
  /// Alle Beziehungen von [e], egal in welcher der beiden Ideen sie gespeichert sind.
  List<RelationView> relationsOf(Entry e) {
    final out = <RelationView>[];
    for (final r in e.relations) {
      final other = entry(r.to);
      if (other != null && !other.deleted) out.add(RelationView(owner: e, relation: r, other: other, outgoing: true));
    }
    for (final x in entries) {
      if (x.id == e.id) continue;
      for (final r in x.relations) {
        if (r.to == e.id) out.add(RelationView(owner: x, relation: r, other: x, outgoing: false));
      }
    }
    return out;
  }

  /// Alle Beziehungen zwischen Ideen der Menge [ids] (für ein Beziehungsnetz), je einmal.
  List<RelationView> relationsAmong(Set<String> ids) => [
        for (final id in ids)
          if (entry(id) case final e? when !e.deleted)
            for (final r in e.relations)
              if (ids.contains(r.to) && entry(r.to) != null && !entry(r.to)!.deleted)
                RelationView(owner: e, relation: r, other: entry(r.to)!, outgoing: true),
      ];

  Future<void> addRelation(Entry from, Entry to, {required String kind, String label = '', String back = ''}) async {
    from.relations = [...from.relations, Relation(id: _uuid.v4(), to: to.id, kind: kind, label: label.trim(), back: back.trim())];
    await saveEntry(from);
  }

  Future<void> updateRelation(Entry owner, Relation r) async {
    owner.relations = [for (final x in owner.relations) x.id == r.id ? r : x];
    await saveEntry(owner);
  }

  Future<void> removeRelation(Entry owner, String relationId) async {
    owner.relations = owner.relations.where((x) => x.id != relationId).toList();
    await saveEntry(owner);
  }

  // ---- Teil von ----
  List<Entry> partsOf(Entry e) =>
      entries.where((x) => x.parentId == e.id).toList()..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  /// Würde [parent] als übergeordnete Idee von [e] einen Kreis bilden?
  bool wouldLoop(Entry e, String parent) {
    String? cur = parent;
    for (var i = 0; cur != null && i < 100; i++) {
      if (cur == e.id) return true;
      cur = entry(cur)?.parentId;
    }
    return false;
  }

  // ---- Namen erkennen ----
  final Map<String, (int, NameMatcher)> _nameMatchers = {};

  /// Erkennt Titel der Ideen einer Welt in Texten (nur Ideen mit Typ, damit normale Notizen nicht stören).
  NameMatcher nameMatcher([String? worldId]) {
    final w = worldId ?? currentWorldId;
    final cached = _nameMatchers[w];
    if (cached != null && cached.$1 == _version) return cached.$2;
    final titles = <String, String>{};
    for (final e in worldEntries(w)) {
      final t = e.title.trim();
      if (t.isNotEmpty && e.typeId != null && type(e.typeId) != null) titles.putIfAbsent(t, () => e.id);
    }
    final m = NameMatcher(titles);
    _nameMatchers[w] = (_version, m);
    return m;
  }

  // ---- Beziehungsnetze ----
  static bool isRelationNet(Board b) => b.extra['kind'] == 'relations';

  List<Board> get relationNets => allBoards.where((b) => isRelationNet(b) && boardWorld(b) == currentWorldId).toList();

  Future<Board> createRelationNet(String name) async {
    final order = allBoards.isEmpty ? 0 : allBoards.map((b) => b.order).reduce(max) + 1;
    final b = Board(id: newId(), name: name.trim().isEmpty ? tr('Beziehungsnetz') : name.trim(), order: order);
    b.extra['kind'] = 'relations';
    if (currentWorldId != defaultWorldId) b.extra['worldId'] = currentWorldId;
    await saveBoard(b);
    return b;
  }

  // ---- Landkarten ----
  /// Karten der gewählten Welt.
  List<WorldMap> get maps => allMaps.where((m) => m.worldId == currentWorldId || (world(m.worldId) == null && currentWorldId == defaultWorldId)).toList();

  List<WorldMap> get allMaps => _maps.values.where((m) => !m.deleted).toList()
    ..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  WorldMap? map(String? id) {
    final m = _maps[id];
    return m == null || m.deleted ? null : m;
  }

  String? mapImagePath(WorldMap m) => m.image == null ? null : p.join(root.path, 'maps', m.id, m.image);

  Future<void> saveMap(WorldMap m) async {
    m.updatedAt = DateTime.now();
    _maps[m.id] = m;
    _dirtyMaps.remove(m.id);
    final json = m.toJson();
    _mapBase[m.id] = json;
    await _writeJson(p.join(root.path, 'maps', '${m.id}.json'), json);
    _changed();
    notifyListeners();
  }

  /// Karten mit ungespeicherten Änderungen (Pins, Stempel), wie bei den Storyboards: gespeichert wird
  /// beim Verlassen der Karte, beim Schließen der App oder mit Strg+S.
  final Set<String> _dirtyMaps = {};

  /// Karten mit ausgeschaltetem Schalter „Speichern“: Änderungen werden beim Verlassen verworfen.
  final Set<String> _heldMaps = {};

  /// Stand jeder Karte, wie er zuletzt gelesen oder gespeichert wurde.
  final Map<String, Map<String, dynamic>> _mapBase = {};
  bool isMapDirty(String id) => _dirtyMaps.contains(id);

  /// Merkt eine Änderung an der Karte vor (gespeichert wird später).
  void touchMap(WorldMap m) {
    _maps[m.id] = m;
    _dirtyMaps.add(m.id);
  }

  void holdMap(String id, bool hold) => hold ? _heldMaps.add(id) : _heldMaps.remove(id);

  /// Karte verlassen: vorgemerkte Änderungen speichern oder (Schalter aus) verwerfen.
  Future<void> leaveMap(String id) async {
    final held = _heldMaps.remove(id);
    if (!_dirtyMaps.contains(id)) return;
    final m = _maps[id];
    if (m == null || m.deleted) {
      _dirtyMaps.remove(id);
    } else if (held) {
      _dirtyMaps.remove(id);
      final base = _mapBase[id];
      final old = base == null ? null : WorldMap.fromJson(deepCopyJson(base));
      if (old != null) m.assignFrom(old);
      // Nicht mitten im Aufbau der Oberfläche melden (die Seite wird gerade geschlossen).
      await Future<void>.value();
      notifyListeners();
    } else {
      await saveMap(m);
    }
  }

  Future<void> commitMaps() async {
    for (final id in _dirtyMaps.toList()) {
      final m = _maps[id];
      if (_heldMaps.contains(id)) continue;
      if (m == null || m.deleted) {
        _dirtyMaps.remove(id);
      } else {
        await saveMap(m);
      }
    }
  }

  /// Name, Kachelzahl … sofort speichern, ohne ungespeicherte Pins und Stempel mitzunehmen.
  Future<void> saveMapProps(WorldMap m, Set<String> keys) async {
    final base = _mapBase[m.id];
    if (!_dirtyMaps.contains(m.id) || base == null) return saveMap(m);
    m.updatedAt = DateTime.now();
    final json = _withProps(base, m.toJson(), keys);
    _mapBase[m.id] = json;
    await _writeJson(p.join(root.path, 'maps', '${m.id}.json'), json);
    _changed();
    notifyListeners();
  }

  static Map<String, dynamic> _withProps(Map<String, dynamic> base, Map<String, dynamic> now, Set<String> keys) {
    final json = {...base};
    for (final k in {...keys, 'updatedAt'}) {
      now.containsKey(k) ? json[k] = now[k] : json.remove(k);
    }
    return json;
  }

  /// Frisch gelesene Karten übernehmen. Ungespeicherte Pins und Stempel bleiben dabei erhalten und
  /// werden mit einem neuen Stand vom Abgleich zusammengeführt.
  Map<String, WorldMap> _mergeLoadedMaps(Map<String, WorldMap> loaded) {
    final out = <String, WorldMap>{};
    for (final e in loaded.entries) {
      final diskJson = e.value.toJson();
      final cur = _maps[e.key];
      final base = _mapBase[e.key];
      _mapBase[e.key] = diskJson;
      if (cur == null || !_dirtyMaps.contains(e.key)) {
        out[e.key] = e.value;
        continue;
      }
      out[e.key] = cur;
      if (base != null && _sameJson(base, diskJson)) continue;
      final merged = WorldMap.fromJson(mergeMapJson(base, {...cur.toJson(), 'updatedAt': DateTime.now().toUtc().toIso8601String()}, diskJson));
      if (merged != null) cur.assignFrom(merged);
    }
    for (final id in _dirtyMaps) {
      final m = _maps[id];
      if (m != null && !out.containsKey(id)) out[id] = m;
    }
    return out;
  }

  /// Neue Karte in der gewählten Welt; das Bild wird in den Datenordner kopiert. [setup] richtet sie vor
  /// dem ersten Speichern ein (Kartenart, Stil).
  Future<WorldMap> createMap(String name, PlatformFile? image, {void Function(WorldMap m)? setup}) async {
    final order = allMaps.isEmpty ? 0 : allMaps.map((m) => m.order).reduce(max) + 1;
    final m = WorldMap(id: _uuid.v4(), name: name.trim().isEmpty ? tr('Neue Karte') : name.trim(), worldId: currentWorldId, order: order);
    setup?.call(m);
    if (image != null) await setMapImage(m, image);
    await saveMap(m);
    return m;
  }

  /// Bild unter der Karte wegnehmen: danach ist sie nur noch gezeichnet.
  Future<void> clearMapImage(WorldMap m) async {
    final old = mapImagePath(m);
    m.image = null;
    await saveMap(m);
    if (old != null && await File(old).exists()) await File(old).delete();
  }

  Future<void> setMapImage(WorldMap m, PlatformFile image) async {
    await _setMapImage(m, image.name, (target) async {
      if (image.path != null) {
        await File(image.path!).copy(target.path);
      } else {
        await target.writeAsBytes(await image.readAsBytes());
      }
    });
  }

  /// Bild aus Bytes (z. B. eingebautes Pergament, ab 1.23.0).
  Future<void> setMapImageBytes(WorldMap m, String fileName, List<int> bytes) =>
      _setMapImage(m, fileName, (target) => target.writeAsBytes(bytes));

  Future<void> _setMapImage(WorldMap m, String fileName, Future<void> Function(File target) write) async {
    final dir = Directory(p.join(root.path, 'maps', m.id));
    await dir.create(recursive: true);
    final name = safeAttachmentName(fileName);
    final target = File(p.join(dir.path, name));
    await write(target);
    final old = m.image;
    m.image = name;
    if (old != null && old != name) {
      final f = File(p.join(dir.path, old));
      if (await f.exists()) await f.delete();
    }
  }

  Future<void> deleteMap(WorldMap m) async {
    _heldMaps.remove(m.id);
    final dir = Directory(p.join(root.path, 'maps', m.id));
    if (await dir.exists()) await dir.delete(recursive: true);
    m
      ..deleted = true
      ..clearContent();
    for (final o in allMaps) {
      if (o.pins.any((x) => x.mapId == m.id)) {
        for (final x in o.pins.where((x) => x.mapId == m.id)) {
          x.mapId = null;
        }
        await saveMap(o);
      }
    }
    await saveMap(m);
  }

  /// Karten mit einem Pin oder Reich zu [e] (Rückverweis „liegt auf Karte …“).
  List<WorldMap> mapsOfEntry(Entry e) =>
      allMaps.where((m) => m.pins.any((x) => x.entryId == e.id) || m.realms.any((x) => x.entryId == e.id)).toList();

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
    final oldTags = e.tags;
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
    await _forgetUnusedTags(oldTags);
  }

  /// Leere Idee, die beim Schließen wieder verschwinden darf: nichts eingetragen, und auch sonst
  /// zeigt nichts auf sie (Verknüpfung, Beziehung, Termin, Board, Landkarte).
  bool isDisposable(Entry e, {String? exceptCard}) => !e.deleted && e.isBlank && !_isReferenced(e, exceptCard: exceptCard);

  bool _isReferenced(Entry e, {String? exceptCard}) =>
      _entries.values.any((x) =>
          !x.deleted &&
          x.id != e.id &&
          (x.links.contains(e.id) || x.parentId == e.id || x.relations.any((r) => r.to == e.id) || _refersTo(x, e.id))) ||
      eventsOfEntry(e).isNotEmpty ||
      allBoards.any((b) => b.cards.any((c) => c.entryId == e.id && c.id != exceptCard)) ||
      mapsOfEntry(e).isNotEmpty;

  static bool _refersTo(Entry x, String id) =>
      x.extra['fields'] is Map && (x.extra['fields'] as Map).values.any((v) => v is List && v.contains(id));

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
    final isNew = !tagCounts.containsKey(t);
    e.tags = [...e.tags, t];
    await saveEntry(e);
    // Neue Tags bekommen gleich eine zufällige Farbe (bevorzugt eine, die noch kein Tag hat).
    if (isNew && tagColor(t) == null) await setTagColor(t, randomTagColor());
  }

  /// Zufällige Farbe aus der Palette, möglichst eine, die noch kein Tag benutzt.
  int randomTagColor() {
    final used = {for (final s in _tagStyles.values) if (!s.deleted) s.color};
    final free = categoryColors.where((c) => !used.contains(c)).toList();
    final pool = free.isEmpty ? categoryColors : free;
    return pool[Random().nextInt(pool.length)];
  }

  Future<void> removeTag(Entry e, String tag) async {
    e.tags = e.tags.where((t) => t != tag).toList();
    await saveEntry(e);
    await _forgetUnusedTags([tag]);
  }

  /// Tags, die keine Idee mehr benutzt, verschwinden ganz: aus Filter, Zeitleisten und Farben.
  Future<void> _forgetUnusedTags(Iterable<String> candidates) async {
    final used = tagCounts;
    final gone = candidates.where((t) => !used.containsKey(t)).toSet();
    if (gone.isEmpty) return;
    filter.tags.removeAll(gone);
    for (final b in allBoards) {
      if (b.strands.any(gone.contains)) {
        b.strands = b.strands.where((x) => !gone.contains(x)).toList();
        if (isBoardDirty(b.id)) {
          touchBoard(b);
        } else {
          await saveBoard(b);
        }
      }
    }
    for (final t in gone) {
      if (tagColor(t) != null) await setTagColor(t, null);
    }
    notifyListeners();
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
    for (final b in allBoards.where((b) => b.strands.contains(from))) {
      b.strands = {for (final x in b.strands) x == from ? t : x}.toList();
      if (isBoardDirty(b.id)) {
        touchBoard(b);
      } else {
        await saveBoard(b);
      }
    }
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
    await _forgetUnusedTags([tag]);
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

  /// Dateiname für die Dateiablage: ohne verbotene Zeichen und so, dass der Abgleich ihn nicht
  /// überspringt (Namen mit Punkt am Anfang oder auf „.tmp“ hält er für Hilfsdateien).
  static String safeAttachmentName(String raw) {
    var name = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (name.isEmpty) name = 'Datei';
    if (name.startsWith('.')) name = '_${name.substring(1)}';
    if (name.toLowerCase().endsWith('.tmp')) name = '${name.substring(0, name.length - 4)}_tmp';
    return name;
  }

  /// Dateinamen, die der Abgleich nie überträgt (Zwischendateien, versteckte Dateien): nicht als Anhang zeigen.
  static bool isUnsyncedName(String name) => name.startsWith('.') || name.toLowerCase().endsWith('.tmp');

  /// Repariert Anhänge aus älteren Versionen, die nicht abgeglichen werden konnten:
  /// - Namen, die sich nur in Groß-/Kleinschreibung unterscheiden (Dropbox und Windows kennen den
  ///   Unterschied nicht): die weiteren bekommen „ (2)“ usw.
  /// - „.xyz“ (versteckt) wird „_xyz“, „notiz.tmp“ wird „notiz_tmp“.
  /// - Liegengebliebene Zwischendateien eines abgebrochenen Abgleichs („bild.jpg.tmp“, älter als ein Tag) weg.
  /// Gibt die Zahl der geänderten Dateien zurück.
  static Future<int> repairAttachmentNames(Directory root) async {
    var changed = 0;
    final entriesDir = Directory(p.join(root.path, 'entries'));
    if (!await entriesDir.exists()) return 0;
    final old = DateTime.now().subtract(const Duration(days: 1));
    await for (final d in entriesDir.list()) {
      if (d is! Directory) continue;
      final dir = Directory(p.join(d.path, 'files'));
      if (!await dir.exists()) continue;
      final files = await dir.list().where((f) => f is File).cast<File>().toList();
      files.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
      final taken = <String>{};
      final toFix = <File>[];
      for (final f in files) {
        final name = p.basename(f.path);
        if (isUnsyncedName(name)) {
          toFix.add(f);
        } else if (!taken.add(name.toLowerCase())) {
          toFix.add(f);
        }
      }
      for (final f in toFix) {
        final name = p.basename(f.path);
        try {
          if (name.toLowerCase().endsWith('.tmp')) {
            // Gerade in Arbeit (Abgleich läuft)? Dann nicht anfassen.
            if ((await f.stat()).modified.isAfter(old)) continue;
            final stem = name.substring(0, name.length - 4);
            // Zwischendatei des Abgleichs: „bild.jpg.tmp“, „bild.jpg.r.tmp“ usw.
            if (p.extension(stem).isNotEmpty && !name.startsWith('.')) {
              await f.delete();
              changed++;
              continue;
            }
          }
          var target = safeAttachmentName(name);
          final base = p.basenameWithoutExtension(target);
          final ext = p.extension(target);
          var i = 2;
          while (taken.contains(target.toLowerCase())) {
            target = '$base ($i)$ext';
            i++;
          }
          taken.add(target.toLowerCase());
          // Unter Windows/macOS ist „Bild.png“ → „bild (2).png“ ein echtes Umbenennen, kein Überschreiben.
          await f.rename(p.join(dir.path, target));
          changed++;
        } catch (_) {}
      }
    }
    return changed;
  }

  String filePath(Entry e, String name) => p.join(root.path, 'entries', e.id, 'files', name);

  /// Gibt die Namen zurück, die sich nicht übernehmen ließen.
  Future<List<String>> addFiles(Entry e, List<PlatformFile> picked) => _addFiles(e, [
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
  Future<List<String>> addFilePaths(Entry e, List<String> paths) => _addFiles(e, [
        for (final path in paths) (p.basename(path), (File target) => File(path).copy(target.path)),
      ]);

  /// Ein Bild ohne Datei (z. B. ein Bildschirmfoto aus der Zwischenablage).
  Future<List<String>> addFileData(Entry e, String name, List<int> data) =>
      _addFiles(e, [(name, (File target) => target.writeAsBytes(data, flush: true))]);

  /// Läuft gerade noch eine Übernahme? Die nächste wartet, damit gleiche Namen sich nicht in die Quere kommen.
  Future<void> _adding = Future.value();

  /// Gibt die Namen zurück, die sich nicht übernehmen ließen (z. B. gelöscht oder nicht lesbar).
  Future<List<String>> _addFiles(Entry e, List<(String, Future<void> Function(File target))> items) {
    final run = _adding.then((_) => _addFilesNow(e, items));
    _adding = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<List<String>> _addFilesNow(Entry e, List<(String, Future<void> Function(File target))> items) async {
    final dir = Directory(p.join(root.path, 'entries', e.id, 'files'));
    await dir.create(recursive: true);
    final failed = <String>[];
    for (final (rawName, write) in items) {
      var name = safeAttachmentName(rawName);
      final base = p.basenameWithoutExtension(name);
      final ext = p.extension(name);
      var i = 2;
      // Groß/klein zählt nicht: Dropbox (und Windows) unterscheiden „Bild.png“ und „bild.png“ nicht.
      final taken = {for (final f in e.files) f.toLowerCase()};
      while (taken.contains(name.toLowerCase())) {
        name = '$base ($i)$ext';
        i++;
      }
      final target = File(p.join(dir.path, name));
      try {
        await write(target);
        e.files = [...e.files, name]..sort();
      } catch (err) {
        debugPrint('Datei nicht übernommen: $err');
        failed.add(rawName);
        try {
          if (await target.exists()) await target.delete();
        } catch (_) {}
      }
    }
    if (failed.length < items.length) await saveEntry(e);
    return failed;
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

  /// Kennung eines aus einer .ics-Datei übernommenen Termins (UID, bei Serien UID + Tag).
  static const icsKeyField = 'icsKey';

  /// Wie viele der Termine aus einer .ics-Datei gibt es hier schon (früher importiert)?
  int alreadyImported(List<IcsEvent> list) {
    final have = {for (final ev in _events.values) if (!ev.deleted && ev.extra[icsKeyField] is String) ev.extra[icsKeyField]};
    return list.where((x) => have.contains(x.key)).length;
  }

  /// Übernimmt Termine aus einer .ics-Datei als eigene Termine (werden abgeglichen, können erinnern).
  /// Schon früher importierte (gleiche Kennung) werden nur aktualisiert, nicht doppelt angelegt;
  /// Haken und Verknüpfungen bleiben dabei erhalten. Gibt (neu, aktualisiert) zurück.
  /// Name der .ics-Datei, aus der ein Termin stammt (für die Liste „Importierte Kalenderdateien“).
  static const icsFileField = 'icsFile';

  /// Importierte .ics-Dateien: Dateiname → Zahl der Termine (null = früher importiert, ohne Namen).
  Map<String?, int> get icsImports {
    final out = <String?, int>{};
    for (final ev in _events.values) {
      if (ev.deleted || ev.extra[icsKeyField] is! String) continue;
      final name = ev.extra[icsFileField];
      final key = name is String && name.isNotEmpty ? name : null;
      out[key] = (out[key] ?? 0) + 1;
    }
    return out;
  }

  /// Löscht alle Termine, die aus der .ics-Datei [file] importiert wurden ([file] null: die früher
  /// importierten ohne Dateinamen). Gibt die Zahl zurück.
  Future<int> deleteIcsImport(String? file) async {
    var n = 0;
    final now = DateTime.now();
    for (final ev in _events.values.toList()) {
      if (ev.deleted || ev.extra[icsKeyField] is! String) continue;
      final name = ev.extra[icsFileField];
      final key = name is String && name.isNotEmpty ? name : null;
      if (key != file) continue;
      ev
        ..deleted = true
        ..entryIds = []
        ..updatedAt = now;
      await _writeJson(p.join(root.path, 'events', '${ev.id}.json'), ev.toJson());
      n++;
    }
    if (n > 0) {
      _changed();
      notifyListeners();
    }
    return n;
  }

  Future<(int, int)> importIcsEvents(List<IcsEvent> list, {int? reminderMinutes, String? fileName}) async {
    final byKey = <String, CalEvent>{
      for (final ev in _events.values)
        if (!ev.deleted && ev.extra[icsKeyField] is String) ev.extra[icsKeyField] as String: ev,
    };
    var added = 0, updated = 0, renamed = 0;
    for (final x in list) {
      // Ganztägig: In iCal ist das Ende der Tag danach, hier der letzte Tag selbst.
      DateTime? end = x.end;
      if (x.allDay && end != null) {
        final last = addDays(dayOf(end), -1);
        end = last.isAfter(dayOf(x.start)) ? last : null;
      } else if (end != null && !end.isAfter(x.start)) {
        end = null;
      }
      final have = byKey[x.key];
      if (have != null) {
        final sameFile = fileName == null || have.extra[icsFileField] == fileName;
        final sameContent = have.title == x.title && have.start == x.start && have.end == end &&
            have.allDay == x.allDay && have.location == x.location;
        if (sameContent && sameFile) continue;
        if (fileName != null) have.extra[icsFileField] = fileName;
        if (sameContent) {
          // Nur der Dateiname kommt dazu (früher importiert): kein „aktualisiert“.
          have.updatedAt = DateTime.now();
          await _writeJson(p.join(root.path, 'events', '${have.id}.json'), have.toJson());
          renamed++;
          continue;
        }
        have
          ..title = x.title
          ..start = x.start
          ..end = end
          ..allDay = x.allDay
          ..location = x.location;
        have.updatedAt = DateTime.now();
        await _writeJson(p.join(root.path, 'events', '${have.id}.json'), have.toJson());
        updated++;
        continue;
      }
      final ev = CalEvent(
        id: _uuid.v4(),
        title: x.title,
        start: x.start,
        end: end,
        allDay: x.allDay,
        location: x.location,
        note: x.description,
        reminderMinutes: reminderMinutes,
        extra: {icsKeyField: x.key, icsFileField: ?fileName},
      );
      _events[ev.id] = ev;
      byKey[x.key] = ev;
      await _writeJson(p.join(root.path, 'events', '${ev.id}.json'), ev.toJson());
      added++;
    }
    if (added + updated + renamed > 0) {
      _changed();
      notifyListeners();
    }
    return (added, updated);
  }

  Future<void> deleteEvent(CalEvent ev) async {
    ev.deleted = true;
    ev.entryIds = [];
    await saveEvent(ev);
    // Einzeln geänderte Termine einer Serie gehören zur Serie und verschwinden mit ihr.
    if (ev.isSeries) {
      for (final x in events.where((x) => x.seriesId == ev.id).toList()) {
        x.deleted = true;
        x.entryIds = [];
        await saveEvent(x);
      }
    }
  }

  /// Lässt einen Tag einer Serie aus (einzelnen Termin löschen).
  Future<void> skipOccurrence(CalEvent series, DateTime day) async {
    final key = dayKey(day);
    if (series.exDates.contains(key)) return;
    series.exDates = [...series.exDates, key];
    series.doneDates = series.doneDates.where((x) => x != key).toList();
    series.doneTimes = {...series.doneTimes}..remove(key);
    await saveEvent(series);
  }

  /// Ändert nur einen Termin einer Serie: Er wird ein eigener Termin, die Serie lässt den Tag aus.
  Future<CalEvent> detachOccurrence(CalEvent series, DateTime day, void Function(CalEvent single) change) async {
    final key = dayKey(day);
    final single = CalEvent(
      id: _uuid.v4(),
      title: series.title,
      start: DateTime(day.year, day.month, day.day, series.start.hour, series.start.minute),
      allDay: series.allDay,
      note: series.note,
      reminderMinutes: series.reminderMinutes,
      entryIds: [...series.entryIds],
      location: series.location,
      end: series.end == null
          ? null
          : series.allDay
          ? addDays(dayOf(day), series.dayCount - 1)
          : DateTime(day.year, day.month, day.day, series.start.hour, series.start.minute).add(series.duration),
      doneAt: series.doneDates.contains(key) ? DateTime.now() : null,
      seriesId: series.id,
      seriesDate: key,
    )..alarm = series.alarm;
    change(single);
    await skipOccurrence(series, day);
    await saveEvent(single);
    return single;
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
  /// Storyboards der gewählten Welt (ohne Beziehungsnetze).
  List<Board> get boards => allBoards.where((b) => !isRelationNet(b) && boardWorld(b) == currentWorldId).toList();

  /// Alle Boards aller Welten, auch Beziehungsnetze.
  List<Board> get allBoards => _boards.values.where((b) => !b.deleted).toList()
    ..sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Board? board(String id) {
    final b = _boards[id];
    return b == null || b.deleted ? null : b;
  }

  String newId() => _uuid.v4();

  /// Taugt [id] als Datei- bzw. Ordnername? (Kennungen aus fremden Dateien, z. B. Board-Import.)
  static bool isSafeId(String id) => RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id);

  Future<Board> createBoard(String name, BoardTemplate template) async {
    final order = allBoards.isEmpty ? 0 : allBoards.map((b) => b.order).reduce((a, b) => a > b ? a : b) + 1;
    final b = Board(id: newId(), name: name.trim().isEmpty ? tr('Neues Board') : name.trim(), order: order,
        groups: templateGroups(template, categoryColors, newId));
    if (currentWorldId != defaultWorldId) b.extra['worldId'] = currentWorldId;
    await saveBoard(b);
    return b;
  }

  /// Ideen, die in einem Board seit dem letzten Speichern neu angelegt wurden. Verwirft man die
  /// Änderungen am Board, verschwinden sie mit (sonst lägen sie ohne Zusammenhang auf der Pinnwand).
  final Map<String, Set<String>> _bornOnBoard = {};
  void bornOnBoard(Board b, Entry e) => (_bornOnBoard[b.id] ??= {}).add(e.id);

  Future<void> saveBoard(Board b) async {
    b.updatedAt = DateTime.now();
    _boards[b.id] = b;
    _bornOnBoard.remove(b.id);
    _dirtyBoards.remove(b.id);
    _dirtyAt.remove(b.id);
    final json = b.toJson();
    await _writeJson(p.join(root.path, 'boards', '${b.id}.json'), json);
    _boardBase[b.id] = json;
    await _dropRecovery(b.id);
    _changed();
    notifyListeners();
  }

  /// Stand jedes Boards, wie er zuletzt gelesen oder gespeichert wurde. Hat jemand anderes (Abgleich)
  /// die Datei inzwischen geändert, werden ungespeicherte Änderungen damit zusammengeführt.
  final Map<String, Map<String, dynamic>> _boardBase = {};

  /// Wann ein Board zuletzt (ungespeichert) geändert wurde.
  final Map<String, DateTime> _dirtyAt = {};

  bool _sameJson(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  /// Ungespeicherter Stand eines Boards als JSON, mit dem Zeitpunkt der letzten Änderung.
  Map<String, dynamic> _pendingJson(Board b) => {
    ...b.toJson(),
    'updatedAt': (_dirtyAt[b.id] ?? DateTime.now()).toUtc().toIso8601String(),
  };

  /// Frisch gelesene Boards übernehmen. Offene Ansichten behalten ihr Board-Objekt; ungespeicherte
  /// Änderungen werden mit dem neuen Stand (z. B. vom Abgleich) zusammengeführt statt ihn zu überdecken.
  Map<String, Board> _mergeLoadedBoards(Map<String, Board> loaded) {
    final out = <String, Board>{};
    for (final e in loaded.entries) {
      final disk = e.value;
      final diskJson = disk.toJson();
      final cur = _boards[e.key];
      final base = _boardBase[e.key];
      _boardBase[e.key] = diskJson;
      if (cur == null) {
        out[e.key] = disk;
        continue;
      }
      out[e.key] = cur;
      if (_dirtyBoards.contains(e.key)) {
        if (base != null && _sameJson(base, diskJson)) continue;
        final merged = Board.fromJson(mergeBoardJson(base, _pendingJson(cur), diskJson));
        final at = _dirtyAt[e.key];
        cur.assignFrom(merged);
        if (at != null) _dirtyAt[e.key] = at;
        _scheduleRecovery(cur);
      } else if (!_sameJson(cur.toJson(), diskJson)) {
        cur.assignFrom(disk);
      }
    }
    // Noch nie gespeicherte, aber vorgemerkte Boards bleiben erhalten.
    for (final id in _dirtyBoards) {
      final b = _boards[id];
      if (b != null && !out.containsKey(id)) out[id] = b;
    }
    return out;
  }

  // ---- Lokale Sicherheitskopie ungespeicherter Storyboard-Änderungen (nur auf diesem Gerät) ----
  Directory get _recoveryDir => Directory(p.join(cacheDir.path, '..', 'board_recovery'));
  final Map<String, Timer> _recoveryTimers = {};

  void _scheduleRecovery(Board b) {
    if (widgetMode || _heldBoards.contains(b.id)) return;
    _recoveryTimers[b.id]?.cancel();
    _recoveryTimers[b.id] = Timer(const Duration(seconds: 3), () => unawaited(_writeRecovery(b.id)));
  }

  Future<void> _writeRecovery(String id) async {
    _recoveryTimers.remove(id);
    final b = _boards[id];
    if (b == null || !_dirtyBoards.contains(id)) return;
    try {
      await _recoveryDir.create(recursive: true);
      final f = File(p.join(_recoveryDir.path, '$id.json'));
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({'base': _boardBase[id], 'board': _pendingJson(b)}));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('Sicherheitskopie Board $id: $e');
    }
  }

  Future<void> _dropAllRecovery() async {
    for (final t in _recoveryTimers.values) {
      t.cancel();
    }
    _recoveryTimers.clear();
    _dirtyAt.clear();
    try {
      if (await _recoveryDir.exists()) await _recoveryDir.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> _dropRecovery(String id) async {
    _recoveryTimers.remove(id)?.cancel();
    try {
      final f = File(p.join(_recoveryDir.path, '$id.json'));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Nach einem Absturz: ungespeicherte Änderungen aus der Sicherheitskopie zurückholen (mit dem
  /// aktuellen Stand zusammengeführt). Sie gelten wieder als ungespeichert. Gibt die Zahl zurück.
  Future<int> restoreBoardRecovery() async {
    var n = 0;
    try {
      if (!await _recoveryDir.exists()) return 0;
      await for (final f in _recoveryDir.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        try {
          final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          final mine = j['board'] as Map<String, dynamic>;
          final base = j['base'] as Map<String, dynamic>?;
          final id = mine['id'] as String;
          final cur = _boards[id];
          final diskJson = cur?.toJson();
          if (diskJson != null && _sameJson({...mine}..remove('updatedAt'), {...diskJson}..remove('updatedAt'))) {
            await f.delete();
            continue;
          }
          final merged = Board.fromJson(diskJson == null ? mine : mergeBoardJson(base, mine, diskJson));
          if (cur == null) {
            _boards[id] = merged;
          } else {
            cur.assignFrom(merged);
          }
          _dirtyBoards.add(id);
          _dirtyAt[id] = DateTime.tryParse(mine['updatedAt'] as String? ?? '')?.toLocal() ?? DateTime.now();
          n++;
        } catch (e) {
          debugPrint('Sicherheitskopie ${f.path}: $e');
        }
      }
    } catch (_) {}
    if (n > 0) notifyListeners();
    return n;
  }

  /// Boards mit Änderungen, die noch nicht gespeichert sind.
  final Set<String> _dirtyBoards = {};
  bool get hasUnsavedBoards => _dirtyBoards.isNotEmpty;
  bool isBoardDirty(String id) => _dirtyBoards.contains(id);

  /// Merkt eine Änderung am Board nur vor: Gespeichert (und abgeglichen) wird erst beim Verlassen
  /// des Storyboards oder mit dem Speichern-Knopf.
  void touchBoard(Board b, {bool notify = false}) {
    _boards[b.id] = b;
    _dirtyAt[b.id] = DateTime.now();
    _scheduleRecovery(b);
    final first = _dirtyBoards.add(b.id);
    if (first || notify) notifyListeners();
  }

  /// Boards, deren Änderungen beim Verlassen verworfen werden (Schalter „Speichern“ aus).
  /// Sie werden nicht gespeichert und bekommen keine Sicherheitskopie.
  final Set<String> _heldBoards = {};
  bool isBoardHeld(String id) => _heldBoards.contains(id);

  /// Schalter „Speichern“ im Storyboard: [hold] = Änderungen nicht speichern.
  void holdBoard(String id, bool hold) {
    if (hold) {
      if (!_heldBoards.add(id)) return;
      unawaited(_dropRecovery(id));
    } else {
      if (!_heldBoards.remove(id)) return;
      final b = _boards[id];
      if (b != null && _dirtyBoards.contains(id)) _scheduleRecovery(b);
    }
  }

  /// Verwirft ungespeicherte Änderungen am Board: zurück auf den zuletzt gespeicherten Stand.
  Future<void> discardBoard(String id) async {
    _heldBoards.remove(id);
    final born = _bornOnBoard.remove(id) ?? const {};
    if (!_dirtyBoards.remove(id)) return;
    _dirtyAt.remove(id);
    await _dropRecovery(id);
    final b = _boards[id];
    final base = _boardBase[id];
    if (b != null && base != null) {
      b.assignFrom(Board.fromJson(jsonDecode(jsonEncode(base)) as Map<String, dynamic>));
    } else if (base == null) {
      _boards.remove(id);
    }
    for (final x in born) {
      final e = _entries[x];
      if (e != null && !e.deleted && !_isReferenced(e)) await deleteEntry(e);
    }
    notifyListeners();
  }

  /// App wird beendet: Boards mit ausgeschaltetem Speichern verwerfen.
  Future<void> discardHeldBoards() async {
    for (final id in _heldBoards.toList()) {
      await discardBoard(id);
    }
  }

  /// Speichert alle vorgemerkten Board-Änderungen (außer denen mit ausgeschaltetem Speichern).
  Future<void> commitBoards() async {
    for (final id in _dirtyBoards.toList()) {
      if (_heldBoards.contains(id)) continue;
      final b = _boards[id];
      if (b == null) {
        _dirtyBoards.remove(id);
        continue;
      }
      await saveBoard(b);
    }
  }

  /// Alles Vorgemerkte speichern (Storyboards und Landkarten): App schließt, Backup, Update.
  Future<void> commitEdits() async {
    await commitBoards();
    await commitMaps();
  }

  /// Name oder Welt eines Boards sofort speichern. Sollen die übrigen Änderungen verworfen werden
  /// (Schalter „Speichern“ aus), bleiben sie dabei ungespeichert.
  Future<void> saveBoardProps(Board b, Set<String> keys) async {
    final base = _boardBase[b.id];
    if (!_dirtyBoards.contains(b.id) || !_heldBoards.contains(b.id) || base == null) return saveBoard(b);
    b.updatedAt = DateTime.now();
    final json = _withProps(base, b.toJson(), keys);
    _boardBase[b.id] = json;
    await _writeJson(p.join(root.path, 'boards', '${b.id}.json'), json);
    _changed();
    notifyListeners();
  }

  /// Ein Board als Datei (mit seinen Ideen und deren Dateien). Gibt die Zahl der Ideen zurück.
  Future<int> exportBoardTo(Board b, String zipPath) async {
    final catIds = {
      for (final c in b.cards)
        if (c.kind == CardKind.idea && c.entryId != null) ?_entries[c.entryId!]?.categoryId,
    };
    final cats = [for (final id in catIds) ?_categories[id]?.toJson()];
    return exportBoard(root.path, b, cats, zipPath);
  }

  /// Liest eine Board-Datei ein. Ideen, die es hier schon gibt, bleiben wie sie sind; fehlende kommen
  /// dazu (Kategorie nach ID oder Name, sonst neu angelegt). Gibt es das Board schon, entsteht eine Kopie.
  Future<Board> importBoardFrom(String zipPath) async {
    final tmp = Directory(p.join((await getTemporaryDirectory()).path, 'board-import'));
    final pkg = await readBoardPackage(zipPath, tmp);
    try {
      // Kategorien zuordnen.
      final catMap = <String, String>{};
      for (final j in pkg.categories) {
        final id = j['id'];
        final name = j['name'];
        if (id is! String || name is! String || !isSafeId(id)) continue;
        if (category(id) != null) {
          catMap[id] = id;
          continue;
        }
        final same = categories.where((c) => normalizeCategoryName(c.name) == normalizeCategoryName(name)).firstOrNull;
        if (same != null) {
          catMap[id] = same.id;
          continue;
        }
        final all = allCategories;
        final c = IdeaCategory(id: id, name: name, color: j['color'] as int? ?? 0xFF4F46E5,
            order: all.isEmpty ? 0 : all.map((x) => x.order).reduce(max) + 1);
        // Neue Kategorien kommen in die gewählte Welt, wie das Board selbst.
        setWorldOfCategory(c, currentWorldId);
        await saveCategory(c);
        catMap[id] = id;
      }
      // Fehlende Ideen übernehmen (samt Dateiablage).
      for (final id in pkg.entryIds) {
        if (!isSafeId(id)) continue;
        final have = _entries[id];
        if (have != null && !have.deleted) continue;
        final src = Directory(p.join(pkg.dir.path, 'entries', id));
        final e = await _readJson(File(p.join(src.path, 'entry.json')), Entry.fromJson);
        // Kennung in der Datei muss zum Ordner passen (sonst landete die Idee woanders als ihre Dateien).
        if (e == null || e.id != id) continue;
        final target = Directory(p.join(root.path, 'entries', id));
        if (await target.exists()) await target.delete(recursive: true);
        await _copyDir(src, target);
        e.categoryId = catMap[e.categoryId] ?? (category(e.categoryId)?.id ?? await newIdeaCategoryIn(currentWorldId));
        final filesDir = Directory(p.join(target.path, 'files'));
        e.files = await filesDir.exists()
            ? (await filesDir.list().where((f) => f is File).map((f) => p.basename(f.path)).where((n) => !isUnsyncedName(n)).toList()..sort())
            : [];
        await saveEntry(e);
      }
      // Board anlegen (als Kopie, wenn es das schon gibt).
      final b = pkg.board;
      final exists = _boards.containsKey(b.id) && !_boards[b.id]!.deleted;
      final order = boards.isEmpty ? 0 : boards.map((x) => x.order).reduce((a, c) => a > c ? a : c) + 1;
      final json = {...b.toJson(), 'id': exists || !isSafeId(b.id) ? newId() : b.id, 'order': order, 'deleted': false};
      // Das Board gehört zur gewählten Welt (die Welt-Kennung aus der Datei gilt hier nicht).
      json.remove('worldId');
      if (currentWorldId != defaultWorldId) json['worldId'] = currentWorldId;
      if (exists) json['name'] = tr('{0} (Kopie)', {'0': b.name});
      final imported = Board.fromJson(json);
      await saveBoard(imported);
      return imported;
    } finally {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }
  }

  static Future<void> _copyDir(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final f in from.list(recursive: true, followLinks: false)) {
      final rel = p.relative(f.path, from: from.path);
      if (f is Directory) {
        await Directory(p.join(to.path, rel)).create(recursive: true);
      } else if (f is File) {
        await Directory(p.dirname(p.join(to.path, rel))).create(recursive: true);
        await f.copy(p.join(to.path, rel));
      }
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
  /// Ideen, die auf einem Storyboard im selben Abschnitt liegen wie [e] (gelten als verknüpft,
  /// werden aber nicht gespeichert). Ergebnis: Idee → „Board › Abschnitt“.
  Map<Entry, String> sameSectionEntries(Entry e) {
    final linked = e.links.toSet();
    final out = <Entry, String>{};
    for (final b in boards) {
      for (final MapEntry(key: g, value: ids) in b.sameSection(e.id).entries) {
        for (final id in ids) {
          final o = _entries[id];
          if (o == null || o.deleted || linked.contains(id) || out.containsKey(o)) continue;
          out[o] = '${b.name} › ${g.title.trim().isEmpty ? tr('Abschnitt') : g.title.trim()}';
        }
      }
    }
    return out;
  }

  List<Board> boardsOfEntry(String entryId) =>
      allBoards.where((b) => !isRelationNet(b) && b.cards.any((c) => c.kind == CardKind.idea && c.entryId == entryId)).toList();

  /// Macht aus einer Notizkarte eine Idee (erste Zeile = Titel, Rest = Text). Sie bleibt an ihrer Stelle.
  Future<Entry> convertNoteToIdea(Board b, BoardCard c, {String? categoryId}) async {
    final lines = c.text.trim().split('\n');
    final e = Entry(id: newId(), categoryId: categoryId ?? await newIdeaCategoryIn(boardWorld(b)),
        title: lines.first.trim(), text: lines.skip(1).join('\n').trim());
    await saveEntry(e);
    bornOnBoard(b, e);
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

  /// Hakt einen Termin ab. Bei Serien und mehrtägigen Terminen nur den Tag [on].
  Future<void> setEventDone(CalEvent ev, bool done, {DateTime? on}) async {
    if (ev.perDay) {
      // In einer älteren Version als Ganzes abgehakt: erst auf die einzelnen Tage verteilen.
      if (ev.legacyAllDone) {
        ev.doneDates = ev.dayKeys;
        ev.doneTimes = {for (final k in ev.doneDates) k: ev.doneAt!};
      }
      final key = dayKey(on ?? ev.start);
      if (ev.doneDates.contains(key) == done) return;
      if (done) {
        ev.doneDates = [...ev.doneDates, key];
        ev.doneTimes = {...ev.doneTimes, key: DateTime.now()};
      } else {
        ev.doneDates = ev.doneDates.where((x) => x != key).toList();
        ev.doneTimes = {...ev.doneTimes}..remove(key);
      }
      // Einmaliger Termin: gilt als erledigt, wenn alle Tage abgehakt sind.
      if (!ev.isSeries) ev.doneAt = ev.dayKeys.every(ev.doneDates.contains) ? DateTime.now() : null;
      await saveEvent(ev);
      return;
    }
    if (ev.done == done) return;
    ev.doneAt = done ? DateTime.now() : null;
    await saveEvent(ev);
  }

  /// Hakt einen Kalender-Eintrag ab (Termin, Erinnerung/Idee oder Abo-Termin).
  Future<void> setItemDone(DayItem it, bool done) async {
    if (it.event != null) return setEventDone(it.event!, done, on: it.day);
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
        if (e.doneAt != null) DoneItem(e.doneAt!, e.title.isEmpty ? tr('Ohne Titel') : e.title, entry: e),
      for (final ev in events)
        if (!ev.perDay && ev.doneAt != null || ev.legacyAllDone)
          DoneItem(ev.doneAt!, ev.title.isEmpty ? tr('Termin') : ev.title, event: ev),
      // Serien und mehrtägige Termine: jeder abgehakte Tag einzeln.
      for (final ev in events)
        if (ev.perDay)
          for (final k in ev.doneDates)
            if (parseDayKey(k) case final d?)
              DoneItem(ev.doneTimes[k] ?? DateTime(d.year, d.month, d.day, ev.start.hour, ev.start.minute),
                  ev.title.isEmpty ? tr('Termin') : ev.title,
                  event: ev, occurrence: d, timeKnown: ev.doneTimes.containsKey(k)),
      for (final d in _externalDone.values)
        if (d.doneAt != null) DoneItem(d.doneAt!, d.title.isEmpty ? tr('Termin') : d.title, external: d),
    ];
    out.sort((a, b) => b.doneAt.compareTo(a.doneAt));
    return out;
  }

  // ---- Feiertage ----
  final Map<int, List<Holiday>> _holidayCache = {};
  final Set<int> _holidayLoading = {};
  List<Holiday> holidays(int year) {
    final cached = _holidayCache[year];
    if (cached != null) return cached;
    final r = holidayRegion;
    switch (r.kind) {
      case 'DE':
        return _holidayCache[year] = holidaysFor(year, r.subdivision);
      case 'US':
        return _holidayCache[year] = usHolidays(year);
      case 'OH':
        // Wird im Hintergrund geladen; bis dahin leer.
        if (_holidayLoading.add(year)) unawaited(_loadOnlineHolidays(r, year));
        return const [];
      default:
        return _holidayCache[year] = const [];
    }
  }

  Future<void> _loadOnlineHolidays(HolidayRegion r, int year) async {
    try {
      final list = await openHolidays.holidays(r.country, r.subdivision, year, I18n.lang);
      if (holidayRegion.toString() != r.toString()) return;
      _holidayCache[year] = list;
      holidayError = null;
    } catch (e) {
      holidayError = tr('Feiertage konnten nicht geladen werden ({0}).', {'0': e});
    } finally {
      _holidayLoading.remove(year);
    }
    notifyListeners();
  }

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

  /// ETag/Last-Modified der letzten Antwort eines Kalender-Abos.
  Future<Map<String, String>> _readFeedMeta(File meta) async {
    try {
      if (!await meta.exists()) return const {};
      return (jsonDecode(await meta.readAsString()) as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String));
    } catch (_) {
      return const {};
    }
  }

  /// Nur das Datum der Datei auffrischen (zeigt der anderen App: gerade erst geladen).
  Future<void> _touch(File f) async {
    try {
      await f.setLastModified(DateTime.now());
    } catch (_) {}
  }

  List<ExternalEvent> _parseFeed(IcsFeed f, String raw) {
    final now = DateTime.now();
    return parseIcs(raw, from: DateTime(now.year - 1), to: DateTime(now.year + 2))
        .map((e) => ExternalEvent(
            title: e.title,
            start: e.start,
            end: e.end,
            allDay: e.allDay,
            feed: f,
            key: e.key,
            location: e.location,
            description: plainNotes(e.description)))
        .toList();
  }

  bool refreshing = false;
  bool _refreshAgain = false;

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
    if (refreshing) {
      // Gerade dazugekommenes oder entferntes Abo: danach noch einmal laden.
      if (ifOlderThan == null) _refreshAgain = true;
      return;
    }
    final feeds = this.feeds;
    if (feeds.isEmpty) return _cleanFeedCache();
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
        final file = File(_cacheFile(f));
        final meta = File('${file.path}.meta');
        final had = await file.exists();
        // Der Server darf mit „nicht geändert“ (304) antworten, dann wird nichts übertragen.
        final validators = had ? await _readFeedMeta(meta) : const <String, String>{};
        final res = await http.get(Uri.parse(url), headers: {
          if (validators['etag'] != null) 'If-None-Match': validators['etag']!,
          if (validators['lastModified'] != null) 'If-Modified-Since': validators['lastModified']!,
        }).timeout(const Duration(seconds: 20));
        if (res.statusCode == 304 && had) {
          await _touch(file);
          list.addAll(_parseFeed(f, await file.readAsString()));
          continue;
        }
        if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
        final body = utf8.decode(res.bodyBytes, allowMalformed: true);
        if (!body.contains('BEGIN:VCALENDAR')) throw tr('kein iCal-Kalender');
        // Nur schreiben, wenn sich der Kalender wirklich geändert hat (der Zeitstempel DTSTAMP ändert
        // sich bei manchen Anbietern bei jedem Abruf und zählt nicht).
        final old = had ? await file.readAsString() : null;
        if (old != null && icsContentEqual(old, body)) {
          await _touch(file);
        } else {
          await file.writeAsString(body);
        }
        final next = {
          if (res.headers['etag'] != null) 'etag': res.headers['etag']!,
          if (res.headers['last-modified'] != null) 'lastModified': res.headers['last-modified']!,
        };
        if (!mapEquals(next, validators)) {
          if (next.isEmpty) {
            if (await meta.exists()) await meta.delete();
          } else {
            await meta.writeAsString(jsonEncode(next));
          }
        }
        list.addAll(_parseFeed(f, body));
      } catch (e) {
        feedError = tr('„{0}“ konnte nicht geladen werden ({e}).', {'0': f.name, 'e': friendlyError(e)});
        final file = File(_cacheFile(f));
        if (await file.exists()) list.addAll(_parseFeed(f, await file.readAsString()));
      }
    }
    externalEvents = list;
    lastFeedRefresh = DateTime.now();
    await _cleanFeedCache();
    refreshing = false;
    if (_refreshAgain) {
      _refreshAgain = false;
      await refreshFeeds();
      return;
    }
    notifyListeners();
  }

  /// Zwischenspeicher abbestellter Kalender (und alte Dateinamen) aufräumen.
  Future<void> _cleanFeedCache() async {
    try {
      final keep = {for (final f in feeds) p.basename(_cacheFile(f))};
      await for (final f in cacheDir.list()) {
        if (f is! File) continue;
        final name = p.basename(f.path);
        final base = name.endsWith('.ics.meta') ? name.substring(0, name.length - 5) : name;
        if (base.endsWith('.ics') && !keep.contains(base)) await f.delete();
      }
    } catch (_) {}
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
      if (ev.isSeries) continue; // Serien: siehe _seriesItems (monatsweise berechnet)
      _addEventDays(ev, ev.start, add);
    }
    for (final ex in externalEvents) {
      final n = ex.dayCount, done = isExternalDone(ex.key);
      for (var i = 0; i < n && i < 366; i++) {
        add(addDays(ex.start, i), DayItem(DayItemKind.external, ex.title,
            external: ex,
            time: ex.allDay || i > 0 ? null : ex.start,
            done: done,
            dayNo: n > 1 ? i + 1 : 0,
            dayCount: n));
      }
    }
    final list = entries;
    for (final e in list) {
      if (e.reminderAt != null) {
        add(e.reminderAt!, DayItem(DayItemKind.reminder, e.title.isEmpty ? tr('Ohne Titel') : e.title,
            entry: e, time: e.reminderAt, done: e.done));
      }
    }
    for (final e in showIdeasInCalendar ? list : const <Entry>[]) {
      add(e.createdAt, DayItem(DayItemKind.idea, e.title.isEmpty ? tr('Ohne Titel') : e.title, entry: e, done: e.done));
    }
    return idx;
  }

  /// Ein (Serien-)Termin an allen Tagen, die er belegt (mehrtägige Termine an jedem Tag).
  void _addEventDays(CalEvent ev, DateTime occ, void Function(DateTime d, DayItem it) add) {
    final n = ev.dayCount;
    final occDay = DateTime(occ.year, occ.month, occ.day);
    for (var i = 0; i < n && i < 366; i++) {
      final d = DateTime(occDay.year, occDay.month, occDay.day + i);
      // Mehrtägige Termine werden pro Tag abgehakt.
      final done = ev.isDoneOn(d);
      add(d, DayItem(DayItemKind.event, ev.title,
          event: ev,
          occurrence: occ,
          time: ev.allDay || i > 0 ? null : occ,
          done: done,
          dayNo: n > 1 ? i + 1 : 0,
          dayCount: n));
    }
  }

  /// Serientermine eines Monats (plus Vorlauf für mehrtägige Termine), bei Bedarf berechnet.
  final Map<int, Map<int, List<DayItem>>> _seriesMonths = {};
  Map<int, List<DayItem>> _seriesMonth(int year, int month) {
    return _seriesMonths.putIfAbsent(year * 100 + month, () {
      final idx = <int, List<DayItem>>{};
      final first = DateTime(year, month, 1), last = DateTime(year, month + 1, 0);
      for (final ev in events) {
        if (!ev.isSeries) continue;
        final lead = ev.dayCount - 1;
        for (final occ in occurrences(ev.start, ev.repeat, DateTime(year, month, 1 - lead), last,
            skip: ev.exDates.toSet())) {
          _addEventDays(ev, occ, (d, it) {
            if (d.isBefore(first) || d.isAfter(last)) return;
            idx.putIfAbsent(d.day, () => []).add(it);
          });
        }
      }
      return idx;
    });
  }

  List<DayItem> itemsOn(DateTime day) {
    final items = <DayItem>[
      for (final h in holidays(day.year))
        if (h.date.year == day.year && h.date.month == day.month && h.date.day == day.day)
          DayItem(DayItemKind.holiday, h.name, official: h.official),
    ];
    final idx = _dayIndex ??= _buildDayIndex();
    final series = _seriesMonth(day.year, day.month)[day.day];
    final plain = idx[_dayKey(day)];
    final rest = [...?plain, ...?series];
    if (rest.isEmpty) return items;
    // Erst Ganztägiges, dann alles mit Uhrzeit der Reihe nach (eigene, abonnierte, Erinnerungen
    // gemischt), zuletzt angelegte Ideen. Gleichstand: Reihenfolge der Arten, dann wie eingelesen.
    int group(DayItem it) => it.kind == DayItemKind.idea ? 2 : (it.time == null ? 0 : 1);
    final order = {for (final (i, it) in rest.indexed) it: i};
    rest.sort((a, b) {
      var c = group(a).compareTo(group(b));
      if (c == 0 && a.time != null && b.time != null) c = a.time!.compareTo(b.time!);
      if (c == 0) c = a.kind.index.compareTo(b.kind.index);
      return c != 0 ? c : order[a]!.compareTo(order[b]!);
    });
    return items..addAll(rest);
  }
}

enum ThemeModeSetting { system, light, dark }

enum DayItemKind { holiday, event, external, reminder, idea }

class DayItem {
  DayItem(this.kind, this.label,
      {this.entry,
      this.event,
      this.external,
      this.time,
      this.official = true,
      this.done = false,
      this.occurrence,
      this.dayNo = 0,
      this.dayCount = 1});
  final DayItemKind kind;

  /// Eigener Termin: Beginn dieses Vorkommens (bei Serien nicht der Serienbeginn).
  final DateTime? occurrence;

  /// Mehrtägige Termine: der wievielte Tag (ab 1) von [dayCount]; 0 = eintägig.
  final int dayNo;

  /// Der Kalendertag, an dem dieser Eintrag steht (bei mehrtägigen Terminen der jeweilige Tag).
  DateTime? get day {
    final o = occurrence;
    if (o == null) return null;
    return DateTime(o.year, o.month, o.day + (dayNo > 0 ? dayNo - 1 : 0));
  }
  final int dayCount;

  /// Ende bei Terminen mit Uhrzeit, die am selben Tag enden.
  DateTime? get endTime {
    if (time == null || dayCount != 1) return null;
    if (event?.end != null) return time!.add(event!.duration);
    final e = external?.end;
    return e != null && e.isAfter(time!) ? e : null;
  }

  String get location => (event?.location ?? external?.location ?? '').trim();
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
  DoneItem(this.doneAt, this.label, {this.entry, this.event, this.external, this.occurrence, this.timeKnown = true});
  final DateTime doneAt;

  /// false: Haken aus einer älteren Version, die Uhrzeit ist geschätzt (Beginn des Termins).
  final bool timeKnown;

  /// Serientermin: der abgehakte Tag.
  final DateTime? occurrence;
  final String label;
  final Entry? entry;
  final CalEvent? event;
  final ExternalDone? external;
}

/// Tiefe Kopie eines JSON-Werts (Maps und Listen werden neu angelegt), damit Änderungen an geladenen
/// Daten nie den Zwischenspeicher verändern.
Map<String, dynamic> deepCopyJson(Map<String, dynamic> m) => _copyJson(m) as Map<String, dynamic>;

Object? _copyJson(Object? v) {
  if (v is Map) return <String, dynamic>{for (final e in v.entries) e.key as String: _copyJson(e.value)};
  if (v is List) return <dynamic>[for (final x in v) _copyJson(x)];
  return v;
}

/// Gleicher Kalenderinhalt? Zeilen mit DTSTAMP (Zeitpunkt des Abrufs) und Zeilenenden zählen nicht.
bool icsContentEqual(String a, String b) {
  if (a == b) return true;
  Iterable<String> norm(String s) =>
      const LineSplitter().convert(s).where((l) => !l.startsWith('DTSTAMP'));
  return listEquals(norm(a).toList(), norm(b).toList());
}
