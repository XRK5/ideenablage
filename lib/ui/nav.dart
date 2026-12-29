import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../store.dart';
import 'shell.dart';

/// Zurück innerhalb der gezeigten Ansicht (Auswahl aufheben, vorige Karte, Suche leeren …).
/// true = damit war der Schritt zurück getan.
bool Function()? pageBack;

/// Strg+F: Suchfeld der gezeigten Ansicht.
VoidCallback? pageFind;

/// Name des gezeigten Bereichs, für „Zurück: …“ in einer Idee.
String Function()? placeName;

/// Ein Ort in der App, zu dem Zurück und Vorwärts führen. Gemerkt wird nur, was den Bereich ausmacht.
class Place {
  const Place._(this.section, this.id, this.worldId);

  factory Place(Section section, {String? categoryId, String? boardId, String? mapId, required String worldId}) => Place._(
    section,
    switch (section) {
      Section.board => categoryId,
      Section.storyboard => boardId,
      Section.maps => mapId,
      _ => null,
    },
    switch (section) {
      Section.calendar || Section.done || Section.settings => null,
      _ => worldId,
    },
  );

  final Section section;

  /// Kategorie, Storyboard oder Landkarte.
  final String? id;
  final String? worldId;

  /// Gibt es das alles noch?
  bool exists(AppStore store) {
    if (worldId != null && store.world(worldId!) == null) return false;
    final id = this.id;
    if (id == null) return true;
    return switch (section) {
      Section.board => store.category(id) != null,
      Section.storyboard => store.board(id) != null,
      Section.maps => store.map(id) != null,
      _ => true,
    };
  }

  @override
  bool operator ==(Object other) => other is Place && other.section == section && other.id == id && other.worldId == worldId;

  @override
  int get hashCode => Object.hash(section, id, worldId);
}

/// Ideen, die nacheinander aus einer anderen heraus geöffnet werden, liegen nicht übereinander,
/// sondern in einem Verlauf: Zurück führt zur vorigen Idee, das X dorthin, wo die erste geöffnet wurde.
class IdeaTrail extends StatefulWidget {
  const IdeaTrail({super.key, required this.first, required this.builder, this.from, this.opened, this.editor = false});
  final String first;
  final Widget Function(BuildContext context, String id, IdeaTrailState trail) builder;

  /// Von wo aus geöffnet wurde (Name, null = nicht benannt).
  final String? from;

  /// Sammelt alle geöffneten Ideen (leere werden am Ende nicht aufgehoben).
  final Set<String>? opened;

  /// Ansicht zum Bearbeiten (sonst Lese-Ansicht des Lexikons).
  final bool editor;

  static final _open = <IdeaTrailState>[];

  /// Liegt gerade eine Idee zuoberst (kein Fenster darüber)? Dann öffnen sich weitere darin.
  static IdeaTrailState? top({required bool editor}) =>
      _open.where((t) => t.widget.editor == editor && (t._route?.isCurrent ?? false)).lastOrNull;

  @override
  State<IdeaTrail> createState() => IdeaTrailState();
}

class IdeaTrailState extends State<IdeaTrail> {
  late final List<String> _ids = [widget.first];
  int _at = 0;

  /// Zählt jeden Wechsel, damit dieselbe Idee an anderer Stelle im Verlauf neu aufgebaut wird.
  int _step = 0;
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    IdeaTrail._open.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    IdeaTrail._open.remove(this);
    super.dispose();
  }

  /// Gerade gezeigte Idee.
  String get current => _ids[_at];

  bool get canForward => _at < _ids.length - 1;

  /// Mehr als eine Idee tief: dann gibt es das X zum Schließen in einem Schritt.
  bool get deep => _at > 0;

  void _go(int to) => setState(() {
    _at = to;
    _step++;
  });

  void open(String id) {
    if (id == _ids[_at]) return;
    widget.opened?.add(id);
    _ids.removeRange(_at + 1, _ids.length);
    _ids.add(id);
    _go(_ids.length - 1);
  }

  void back() {
    if (deep) _go(_at - 1);
  }

  void forward() {
    if (canForward) _go(_at + 1);
  }

  /// Gezeigte Idee gibt es nicht mehr: aus dem Verlauf nehmen und zur vorigen (sonst schließen).
  void leaveDeleted() {
    final gone = _ids[_at];
    final before = [for (final id in _ids.take(_at)) if (id != gone) id];
    if (before.isEmpty) {
      close();
      return;
    }
    _ids
      ..clear()
      ..addAll(before);
    _go(_ids.length - 1);
  }

  void close() => Navigator.of(context).pop();

  /// „Zurück: Name der vorigen Idee“ bzw. des Bereichs, aus dem die erste geöffnet wurde.
  String backLabel(AppStore store) {
    final String? to;
    if (deep) {
      final t = store.entry(_ids[_at - 1])?.title.trim() ?? '';
      to = t.isEmpty ? tr('Ohne Titel') : t;
    } else {
      to = widget.from;
    }
    return to == null ? tr('Zurück') : tr('Zurück: {0}', {'0': to});
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !deep,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) back();
    },
    child: KeyedSubtree(key: ValueKey(_step), child: widget.builder(context, _ids[_at], this)),
  );
}
