// Datenmodelle der App. Jedes Objekt wird als eigene JSON-Datei gespeichert,
// damit der Dropbox-Abgleich pro Eintrag funktioniert.
//
// Felder, die diese Version nicht kennt (z. B. von einer neueren App-Version), werden in
// `extra` aufbewahrt und beim Speichern wieder mitgeschrieben, damit nichts verloren geht.

Map<String, dynamic> _unknown(Map<String, dynamic> j, Set<String> known) =>
    {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value};

/// Bereinigt ein Schlagwort: ohne #, ohne doppelte Leerzeichen, klein geschrieben.
String normalizeTag(String t) =>
    t.trim().replaceFirst(RegExp(r'^#+'), '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

List<String> _stringList(dynamic v) =>
    v is List ? v.whereType<String>().where((s) => s.isNotEmpty).toList() : <String>[];

class IdeaCategory {
  IdeaCategory({
    required this.id,
    required this.name,
    required this.color,
    this.order = 0,
    DateTime? updatedAt,
    this.deleted = false,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        extra = extra ?? {};

  static const _known = {'id', 'name', 'color', 'order', 'updatedAt', 'deleted'};
  final Map<String, dynamic> extra;

  final String id;
  String name;
  int color;
  int order;
  DateTime updatedAt;
  bool deleted;

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'name': name,
        'color': color,
        'order': order,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
      };

  factory IdeaCategory.fromJson(Map<String, dynamic> j) => IdeaCategory(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Ohne Namen',
        color: j['color'] as int? ?? 0xFF4F46E5,
        order: j['order'] as int? ?? 0,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        deleted: j['deleted'] as bool? ?? false,
        extra: _unknown(j, _known),
      );
}

class Entry {
  Entry({
    required this.id,
    required this.categoryId,
    this.title = '',
    this.text = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    this.reminderAt,
    this.deleted = false,
    List<String>? tags,
    List<String>? links,
    this.pinned = false,
    this.doneAt,
    List<CalendarLink>? calendarLinks,
    Map<String, dynamic>? extra,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        tags = tags ?? [],
        links = links ?? [],
        calendarLinks = calendarLinks ?? [],
        extra = extra ?? {};

  static const _known = {
    'id', 'categoryId', 'title', 'text', 'createdAt', 'updatedAt', 'reminderAt', 'deleted', 'tags', 'links', 'pinned', 'calendarLinks', 'doneAt'
  };
  final Map<String, dynamic> extra;

  /// Schlagwörter (klein geschrieben, siehe [normalizeTag]).
  List<String> tags;

  /// IDs verknüpfter Ideen. Die Verknüpfung wird nur hier gespeichert, angezeigt wird sie in beiden Ideen.
  List<String> links;

  /// Verknüpfte Termine aus Kalender-Abos (Google). Eigene Termine speichern ihre Ideen selbst.
  List<CalendarLink> calendarLinks;

  /// Angeheftete Ideen stehen auf der Pinnwand oben.
  bool pinned;

  /// Wann die Idee abgehakt wurde; null = nicht erledigt.
  DateTime? doneAt;
  bool get done => doneAt != null;

  final String id;
  String categoryId;
  String title;
  String text;
  final DateTime createdAt;
  DateTime updatedAt;
  DateTime? reminderAt;
  bool deleted;

  /// Dateinamen im Ordner `files/` des Eintrags (wird beim Laden gefüllt).
  List<String> files = [];

  bool get isEmpty => title.trim().isEmpty && text.trim().isEmpty && files.isEmpty;

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'categoryId': categoryId,
        'title': title,
        'text': text,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'reminderAt': reminderAt?.toUtc().toIso8601String(),
        'deleted': deleted,
        'tags': tags,
        'links': links,
        'pinned': pinned,
        'doneAt': doneAt?.toUtc().toIso8601String(),
        'calendarLinks': [for (final l in calendarLinks) l.toJson()],
      };

  factory Entry.fromJson(Map<String, dynamic> j) => Entry(
        id: j['id'] as String,
        categoryId: j['categoryId'] as String? ?? '',
        title: j['title'] as String? ?? '',
        text: j['text'] as String? ?? '',
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal(),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        reminderAt: DateTime.tryParse(j['reminderAt'] as String? ?? '')?.toLocal(),
        deleted: j['deleted'] as bool? ?? false,
        tags: _stringList(j['tags']).map(normalizeTag).where((t) => t.isNotEmpty).toSet().toList(),
        links: _stringList(j['links']).toSet().toList(),
        pinned: j['pinned'] as bool? ?? false,
        doneAt: DateTime.tryParse(j['doneAt'] as String? ?? '')?.toLocal(),
        calendarLinks: [
          if (j['calendarLinks'] is List)
            for (final l in j['calendarLinks'] as List) ?CalendarLink.fromJson(l),
        ],
        extra: _unknown(j, _known),
      );
}

/// Eigener Termin im App-Kalender.
class CalEvent {
  CalEvent({
    required this.id,
    required this.title,
    required this.start,
    this.allDay = true,
    this.note = '',
    this.reminderMinutes,
    DateTime? updatedAt,
    this.deleted = false,
    this.doneAt,
    List<String>? entryIds,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        entryIds = entryIds ?? [],
        extra = extra ?? {};

  static const _known = {'id', 'title', 'start', 'allDay', 'note', 'reminderMinutes', 'updatedAt', 'deleted', 'entryIds', 'doneAt'};
  final Map<String, dynamic> extra;

  final String id;
  String title;
  DateTime start;
  bool allDay;
  String note;

  /// Minuten vor Beginn, null = keine Erinnerung.
  int? reminderMinutes;
  DateTime updatedAt;
  bool deleted;

  /// Verknüpfte Ideen (IDs).
  List<String> entryIds;

  /// Wann der Termin abgehakt wurde; null = nicht erledigt.
  DateTime? doneAt;
  bool get done => doneAt != null;

  DateTime? get reminderAt {
    if (reminderMinutes == null) return null;
    final base = allDay ? DateTime(start.year, start.month, start.day, 9) : start;
    return base.subtract(Duration(minutes: reminderMinutes!));
  }

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'title': title,
        'start': start.toUtc().toIso8601String(),
        'allDay': allDay,
        'note': note,
        'reminderMinutes': reminderMinutes,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
        'entryIds': entryIds,
        'doneAt': doneAt?.toUtc().toIso8601String(),
      };

  factory CalEvent.fromJson(Map<String, dynamic> j) => CalEvent(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        start: DateTime.tryParse(j['start'] as String? ?? '')?.toLocal() ?? DateTime.now(),
        allDay: j['allDay'] as bool? ?? true,
        note: j['note'] as String? ?? '',
        reminderMinutes: j['reminderMinutes'] as int?,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        deleted: j['deleted'] as bool? ?? false,
        entryIds: _stringList(j['entryIds']).toSet().toList(),
        doneAt: DateTime.tryParse(j['doneAt'] as String? ?? '')?.toLocal(),
        extra: _unknown(j, _known),
      );
}

/// Ein abonnierter Kalender (iCal-Link), z. B. Google Kalender.
class IcsFeed {
  IcsFeed({required this.name, required this.url, required this.color});
  String name;
  String url;
  int color;

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'color': color};
  factory IcsFeed.fromJson(Map<String, dynamic> j) => IcsFeed(
        name: j['name'] as String? ?? 'Kalender',
        url: j['url'] as String? ?? '',
        color: j['color'] as int? ?? 0xFF0E7490,
      );
}

/// Termin aus einem abonnierten Kalender (nur lesend).
class ExternalEvent {
  ExternalEvent({required this.title, required this.start, this.end, required this.allDay, required this.feed, this.key = ''});
  final String title;
  final String key;
  final DateTime start;
  final DateTime? end;
  final bool allDay;
  final IcsFeed feed;
}

/// Verknüpfung einer Idee mit einem Termin aus einem Kalender-Abo (z. B. Google).
/// Titel und Datum werden mitgespeichert, damit sie auch ohne geladenes Abo sichtbar bleiben.
class CalendarLink {
  CalendarLink({required this.key, required this.title, required this.start, this.allDay = true});
  final String key;
  final String title;
  final DateTime start;
  final bool allDay;

  Map<String, dynamic> toJson() =>
      {'key': key, 'title': title, 'start': start.toUtc().toIso8601String(), 'allDay': allDay};

  static CalendarLink? fromJson(dynamic j) {
    if (j is! Map || j['key'] is! String) return null;
    return CalendarLink(
      key: j['key'] as String,
      title: j['title'] as String? ?? '',
      start: DateTime.tryParse(j['start'] as String? ?? '')?.toLocal() ?? DateTime.now(),
      allDay: j['allDay'] as bool? ?? true,
    );
  }
}


/// Farbe eines Tags (Datei `tags/<hash>.json`, wird mit abgeglichen).
class TagStyle {
  TagStyle({required this.name, required this.color, DateTime? updatedAt, this.deleted = false, Map<String, dynamic>? extra})
      : updatedAt = updatedAt ?? DateTime.now(),
        extra = extra ?? {};

  static const _known = {'name', 'color', 'updatedAt', 'deleted'};
  final Map<String, dynamic> extra;
  final String name;
  int color;
  DateTime updatedAt;
  bool deleted;

  Map<String, dynamic> toJson() => {
        ...extra,
        'name': name,
        'color': color,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
      };

  static TagStyle? fromJson(Map<String, dynamic> j) {
    final name = normalizeTag(j['name'] as String? ?? '');
    if (name.isEmpty) return null;
    return TagStyle(
      name: name,
      color: j['color'] as int? ?? 0xFF4F46E5,
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      deleted: j['deleted'] as bool? ?? false,
      extra: _unknown(j, _known),
    );
  }
}

/// Erledigt-Haken für einen Termin aus einem Kalender-Abo (Google), Datei `done/<hash>.json`.
/// Titel und Datum werden mitgespeichert, damit die Übersicht „Erledigt“ sie auch ohne Abo zeigt.
/// Wird der Haken entfernt, bleibt die Datei mit `doneAt: null` stehen, damit der Abgleich es weitergibt.
class ExternalDone {
  ExternalDone({
    required this.key,
    required this.title,
    required this.start,
    this.allDay = true,
    this.feedName = '',
    this.doneAt,
    DateTime? updatedAt,
    Map<String, dynamic>? extra,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        extra = extra ?? {};

  static const _known = {'key', 'title', 'start', 'allDay', 'feedName', 'doneAt', 'updatedAt'};
  final Map<String, dynamic> extra;
  final String key;
  final String title;
  final DateTime start;
  final bool allDay;
  final String feedName;
  DateTime? doneAt;
  DateTime updatedAt;

  Map<String, dynamic> toJson() => {
        ...extra,
        'key': key,
        'title': title,
        'start': start.toUtc().toIso8601String(),
        'allDay': allDay,
        'feedName': feedName,
        'doneAt': doneAt?.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  static ExternalDone? fromJson(Map<String, dynamic> j) {
    final key = j['key'];
    if (key is! String || key.isEmpty) return null;
    return ExternalDone(
      key: key,
      title: j['title'] as String? ?? '',
      start: DateTime.tryParse(j['start'] as String? ?? '')?.toLocal() ?? DateTime.now(),
      allDay: j['allDay'] as bool? ?? true,
      feedName: j['feedName'] as String? ?? '',
      doneAt: DateTime.tryParse(j['doneAt'] as String? ?? '')?.toLocal(),
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
      extra: _unknown(j, _known),
    );
  }
}
