// Datenmodelle der App. Jedes Objekt wird als eigene JSON-Datei gespeichert,
// damit der Dropbox-Abgleich pro Eintrag funktioniert.

class IdeaCategory {
  IdeaCategory({
    required this.id,
    required this.name,
    required this.color,
    this.order = 0,
    DateTime? updatedAt,
    this.deleted = false,
  }) : updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String name;
  int color;
  int order;
  DateTime updatedAt;
  bool deleted;

  Map<String, dynamic> toJson() => {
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
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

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
        'id': id,
        'categoryId': categoryId,
        'title': title,
        'text': text,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'reminderAt': reminderAt?.toUtc().toIso8601String(),
        'deleted': deleted,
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
  }) : updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String title;
  DateTime start;
  bool allDay;
  String note;

  /// Minuten vor Beginn, null = keine Erinnerung.
  int? reminderMinutes;
  DateTime updatedAt;
  bool deleted;

  DateTime? get reminderAt {
    if (reminderMinutes == null) return null;
    final base = allDay ? DateTime(start.year, start.month, start.day, 9) : start;
    return base.subtract(Duration(minutes: reminderMinutes!));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'start': start.toUtc().toIso8601String(),
        'allDay': allDay,
        'note': note,
        'reminderMinutes': reminderMinutes,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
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
  ExternalEvent({required this.title, required this.start, this.end, required this.allDay, required this.feed});
  final String title;
  final DateTime start;
  final DateTime? end;
  final bool allDay;
  final IcsFeed feed;
}
