import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../map_assets.dart';
import '../models.dart';
import '../search.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'lexicon.dart';
import 'map_editor.dart';
import 'map_files.dart';
import 'map_new.dart';
import 'map_panels.dart';
import 'map_stage.dart';
import 'nav.dart';
import 'pan_zoom.dart';
import 'storyboard.dart' show SaveSwitch;
import 'symbols_ui.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Wunsch, eine bestimmte Karte zu zeigen (z. B. aus „Liegt auf“ in einer Idee).
final mapRequest = ValueNotifier<String?>(null);

/// Landkarten einer Welt: gezeichnet (ab 1.27.0) oder ein Bild, darauf Pins zu Ideen und Detailkarten.
/// Oben die Werkzeuge, rechts die Einstellungen des Werkzeugs und die Ebenen; am Handy schwebende
/// Leiste und Blätter von unten wie im Storyboard.
class WorldMapsPage extends StatefulWidget {
  const WorldMapsPage({super.key, this.mapId, this.onMap, this.backTo, this.onBack});

  /// Meldet die gezeigte Karte. [step]: vom Nutzer gewechselt, also ein Schritt für „Zurück“.
  final void Function(String id, {required bool step})? onMap;

  /// Name der Karte, zu der „Zurück“ führt (null = zu etwas anderem).
  final String? backTo;

  /// Zurück zur vorigen Karte bzw. zum Storyboard (Knopf links neben dem Titel).
  final VoidCallback? onBack;

  /// Zuerst gezeigte Karte.
  final String? mapId;

  @override
  State<WorldMapsPage> createState() => _WorldMapsPageState();
}

/// Blatt von unten am Handy.
enum _Sheet { tools, settings, layers }

class _WorldMapsPageState extends State<WorldMapsPage> implements MapPanelHost {
  late String? _mapId = widget.mapId;
  AppStore? _store;
  MapEditor? _ed;
  GlobalKey<MapStageState> _stageKey = GlobalKey();
  MapStageState? get _stage => _stageKey.currentState;
  final FocusNode _focus = FocusNode(debugLabel: 'Landkarte');
  @override
  final FocusNode textFocus = FocusNode(debugLabel: 'Kartenschrift');

  bool _phone = false, _collapsed = false, _leaving = false;
  @override
  bool multi = false;
  _Sheet? _sheet;
  double _sheetFrac = .46;

  /// Hinweis zum Werkzeug am Handy, bis zur ersten Berührung der Karte.
  bool _hint = true;

  @override
  double get handleRadius => _phone ? 11 : 7;

  // ---- Karte öffnen und verlassen ----

  @override
  void initState() {
    super.initState();
    pageBack = _onBack;
  }

  @override
  void didUpdateWidget(WorldMapsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mapId != null && widget.mapId != _mapId) _mapId = widget.mapId;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_store != null) return;
    _store = AppScope.of(context);
    // Wie im Storyboard: neuesten Stand holen, dann erst nach dem Schließen wieder automatisch abgleichen.
    _store!.sync.pullIfStale(minGap: const Duration(seconds: 30));
    _store!.sync.editorOpened();
  }

  @override
  void dispose() {
    if (pageBack == _onBack) pageBack = null;
    final sync = _store?.sync, ed = _ed;
    (ed == null ? Future<void>.value() : _close(ed)).whenComplete(() => sync?.editorClosed());
    ed?.dispose();
    _focus.dispose();
    textFocus.dispose();
    super.dispose();
  }

  /// Karte verlassen: speichern oder (Schalter aus) auf den gespeicherten Stand zurücksetzen.
  Future<void> _close(MapEditor ed) async {
    final store = _store!, id = ed.map.id;
    ed.dropEmptyTexts();
    await store.leaveMap(id);
    await tidyStampFiles(store, id);
  }

  /// Vor Befehlen, die sofort auf die Datei wirken (Bild wählen, löschen): Stand abschließen.
  Future<void> _settle() async {
    final ed = _ed;
    if (ed == null) return;
    ed.points.clear();
    await _close(ed);
    ed.saveMode = null;
  }

  MapEditor _editor(WorldMap map) {
    final now = _ed;
    if (now != null && now.map.id == map.id) return now..follow(map);
    if (now != null) {
      unawaited(_close(now));
      WidgetsBinding.instance.addPostFrameCallback((_) => now.dispose());
    }
    final ed = MapEditor(_store!, map);
    // Karten, die nur aus Land bestehen, beginnen mit dem Wasserpinsel.
    ed.set.land = map.land?.grid.cells.contains(0) ?? false;
    // Eigene Stempelbilder gehören zur Karte, von der sie stammen.
    if (ed.set.stamp.startsWith(MapStamp.ownPrefix)) ed.set.stamp = 'castle';
    multi = false;
    _sheet = null;
    _hint = true;
    return _ed = ed;
  }

  WorldMap? _map(AppStore store) {
    final maps = store.maps;
    if (maps.isEmpty) return null;
    final shown = store.map(_mapId);
    if (shown != null) return shown;
    // Sonst die Karte, die in dieser Welt zuletzt offen war (pro Gerät gemerkt).
    final last = store.map(store.prefs.getString(_lastMapKey(store)));
    if (last != null && maps.contains(last)) return last;
    return maps.first;
  }

  static String _lastMapKey(AppStore store) => 'lastMap_${store.currentWorldId}';

  /// Merkt sich die gezeigte Karte, damit sie beim nächsten Öffnen wieder kommt.
  void _rememberMap(AppStore store, WorldMap map) {
    final key = _lastMapKey(store);
    if (store.prefs.getString(key) == map.id || !store.maps.contains(map)) return;
    unawaited(store.prefs.setString(key, map.id));
  }

  /// Andere Karte zeigen. Zurück führt wieder zu dieser.
  void _switchTo(String id) {
    if (id == _mapId) return;
    setState(() => _mapId = id);
    widget.onMap?.call(id, step: true);
  }

  /// Esc oder Zurück: Blatt zu, Angefangenes und Auswahl aufheben, Werkzeug weglegen.
  bool _onBack() {
    if (_leaving) return false;
    if (_sheet != null) {
      setState(() => _sheet = null);
      return true;
    }
    if (_stage?.escape() ?? false) return true;
    if (multi) {
      setState(() => multi = false);
      return true;
    }
    final ed = _ed;
    if (ed == null || ed.tool == MapTool.select) return false;
    ed.tool = MapTool.select;
    return true;
  }

  /// Pfeil neben dem Titel: verlässt die Seite sofort.
  void _leave() {
    _leaving = true;
    widget.onBack?.call();
    _leaving = false;
  }

  // ---- Karten anlegen, Bild, umbenennen, löschen ----

  Future<void> _newMap() async {
    final store = _store!;
    final n = await showNewMapDialog(context);
    if (n == null || !mounted) return;
    PlatformFile? file;
    if (n.source == MapSource.file) {
      final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
      if (picked.isEmpty || !mounted) return;
      file = picked.first;
    }
    await _settle();
    final m = await store.createMap(n.name, file, setup: n.setup);
    if (file != null) {
      await _fitFrame(m);
      await store.saveMap(m);
    }
    final parchment = n.parchment;
    if (parchment != null) {
      await store.setMapImageBytes(m, parchment.file, (await rootBundle.load(parchment.asset)).buffer.asUint8List());
      if (n.source == MapSource.sample) {
        m.stamps.addAll([for (final (a, x, y, size) in sampleStamps) MapStamp(id: store.newId(), asset: a, x: x, y: y, size: size)]);
      }
      await store.saveMap(m);
    }
    if (!mounted) return;
    _switchTo(m.id);
    // Gleich mit dem Werkzeug anfangen, das zur Kartenart passt.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_ed?.map.id != m.id) return;
      _ed!.tool = switch (m.kind) {
        MapKind.world => MapTool.land,
        MapKind.region => MapTool.terrain,
        _ => MapTool.select,
      };
    });
  }

  /// Seitenverhältnis des Bildes übernehmen. Was gezeichnet ist, behält seinen Platz im Rahmen.
  Future<void> _fitFrame(WorldMap m, {double? from}) async {
    final path = _store!.mapImagePath(m);
    if (path == null) return;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? desc;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(path);
      desc = await ui.ImageDescriptor.encoded(buffer);
      final to = desc.height / desc.width;
      if (from != null && (from - to).abs() > .001) stretchContent(m, to / from);
      m.aspect = to;
    } catch (_) {
      // Bild nicht lesbar: Rahmen bleibt.
    } finally {
      desc?.dispose();
      buffer?.dispose();
    }
  }

  Future<void> _pickImage(WorldMap m) async {
    final store = _store!, ed = _ed!;
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    final from = ed.size.isEmpty ? null : ed.size.height / ed.size.width;
    await _settle();
    final old = store.mapImagePath(m);
    await store.setMapImage(m, picked.first);
    if (old != null) unawaited(mapImageProvider(old).evict());
    await _fitFrame(m, from: from);
    m.revision++;
    await store.saveMap(m);
    if (mounted) setState(() => _stageKey = GlobalKey());
  }

  Future<void> _dropImage(WorldMap m) async {
    final store = _store!, old = store.mapImagePath(m);
    await _settle();
    if (old != null) unawaited(mapImageProvider(old).evict());
    m
      ..chosenStyle ??= MapStyle.parchment
      ..revision += 1;
    await store.clearMapImage(m);
    if (mounted) setState(() => _stageKey = GlobalKey());
  }

  Future<void> _rename(WorldMap m) async {
    final name = await _askName(context, tr('Umbenennen'), m.name);
    if (name == null || name.isEmpty) return;
    m.name = name;
    await _store!.saveMapProps(m, {'name'});
  }

  Future<void> _delete(WorldMap m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Karte löschen?')),
        content: Text(tr('Alles auf „{0}“ wird gelöscht. Die Ideen bleiben.', {'0': m.name})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _settle();
    await _store!.deleteMap(m);
    if (mounted) setState(() => _mapId = null);
  }

  void _setStyle(MapStyle s) => _ed?.edit(() => _ed!.map.chosenStyle = s);

  // ---- Pins, Reiche, Schrift (Aufrufe von der Karte und aus den Einstellungen) ----

  @override
  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  void _setPin(MapPin pin, void Function(MapPin p) change) {
    final next = pin.clone();
    change(next);
    _ed!.edit(() => _ed!.put(next));
  }

  /// Neuer Pin bei [at] (Karten-Einheiten): Ort anlegen, Idee wählen oder Detailkarte verknüpfen.
  @override
  Future<void> placePin(Offset at) async {
    final ed = _ed!, size = ed.size;
    final choice =
        ed.pinTarget ??
        await showDialog<Object>(
          context: context,
          builder: (_) => _IdeaPicker(title: tr('Pin setzen'), map: ed.map, create: true, maps: true),
        );
    if (!mounted || choice == null) return;
    ed.pinTarget = null;
    final pin = MapPin(id: _store!.newId(), x: (at.dx / size.width).clamp(0, 1), y: (at.dy / size.height).clamp(0, 1), showName: ed.set.pinNames);
    if (choice is Entry) {
      pin.entryId = choice.id;
    } else if (choice is WorldMap) {
      pin.mapId = choice.id;
      pin.label = choice.name;
    } else if (choice is String && choice.trim().isNotEmpty) {
      pin.entryId = (await _createPlace(choice.trim())).id;
    } else {
      return;
    }
    if (!mounted || _ed != ed) return;
    ed.edit(() => ed.put(pin));
    ed.select([pin.id]);
  }

  @override
  Future<void> choosePin(PinChoice what) async {
    final ed = _ed!;
    Object? v;
    if (what == PinChoice.place) {
      v = await _askName(context, tr('Name des neuen Orts'), '');
    } else if (what == PinChoice.map) {
      v = await _pickMap(tr('Detailkarte verknüpfen'), ed.map);
    } else {
      v = await showDialog<Object>(
        context: context,
        builder: (_) => _IdeaPicker(title: tr('Bestehende Idee wählen'), map: ed.map),
      );
    }
    if (!mounted || v == null || v == '') return;
    ed.pinTarget = v;
    if (_phone) _sheet = null;
    ed.notify();
    setState(() {});
  }

  /// Neuer Ort in der gewählten Welt: in die Kategorie, in der schon die meisten Orte liegen.
  Future<Entry> _createPlace(String name) async {
    final store = _store!;
    final counts = <String, int>{};
    for (final e in store.worldEntries().where((e) => e.typeId == 'ort')) {
      counts[e.categoryId] = (counts[e.categoryId] ?? 0) + 1;
    }
    final cats = store.categories;
    String catId;
    if (counts.isNotEmpty) {
      catId = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    } else if (cats.isNotEmpty) {
      catId = cats.first.id;
    } else {
      catId = (await store.addCategory(tr('Orte'), categoryColors.first)).id;
    }
    final e = await store.createEntry(catId);
    e
      ..title = name
      ..typeId = 'ort';
    await store.saveEntry(e);
    return e;
  }

  Future<WorldMap?> _pickMap(String title, WorldMap here) {
    final others = _store!.maps.where((x) => x.id != here.id).toList();
    return showDialog<WorldMap>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(title),
        children: [
          if (others.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(tr('Keine weitere Karte in dieser Welt.'))),
          for (final o in others) SimpleDialogOption(onPressed: () => Navigator.pop(c, o), child: Text(o.name)),
        ],
      ),
    );
  }

  /// Antippen eines Pins: Vorschau der Idee bzw. Sprung zur Detailkarte.
  @override
  Future<void> openPin(MapPin pin) async {
    final store = _store!;
    final e = pin.entryId == null ? null : store.entry(pin.entryId!);
    final target = pin.mapId == null ? null : store.map(pin.mapId);
    if ((e == null || e.deleted) && target != null) {
      _switchTo(target.id);
      return;
    }
    final v = await showDialog<String>(
      context: context,
      builder: (c) => _Preview(entry: e, target: target),
    );
    if (mounted && v != null) await _pinAction(v, pin, e, target);
  }

  Future<void> _pinAction(String v, MapPin pin, Entry? e, WorldMap? target) async {
    if (v == 'open' && e != null) {
      await openEntry(context, e);
    } else if (v == 'map' && target != null) {
      _switchTo(target.id);
    } else if (v == 'symbol') {
      await pinSymbol(pin);
    } else if (v == 'link') {
      await pinDetail(pin);
    } else if (v == 'remove') {
      _ed!.edit(() => _ed!.removeIds({pin.id}));
    }
  }

  @override
  Future<void> pinSymbol(MapPin pin) async {
    final v = await showSymbolPicker(context, current: pin.symbol);
    if (v != null && mounted) _setPin(pin, (p) => p.symbol = v.isEmpty ? null : v);
  }

  @override
  Future<void> pinDetail(MapPin pin) async {
    final m = await _pickMap(tr('Detailkarte verknüpfen …'), _ed!.map);
    if (m != null && mounted) _setPin(pin, (p) => p.mapId = m.id);
  }

  @override
  Future<void> openRealm(MapRealm realm) async {
    final e = realm.entryId == null ? null : _store!.entry(realm.entryId!);
    if (e == null || e.deleted) return linkRealm(realm);
    final v = await showDialog<String>(
      context: context,
      builder: (c) => _Preview(entry: e, target: null, pin: false),
    );
    if (v == 'open' && mounted) await openEntry(context, e);
  }

  @override
  Future<void> linkRealm(MapRealm realm) async {
    final ed = _ed!;
    final v = await showDialog<Object>(
      context: context,
      builder: (_) => _IdeaPicker(title: tr('Idee verknüpfen'), map: ed.map, create: true, name: realm.name),
    );
    if (!mounted || v == null) return;
    final e = v is Entry ? v : await _createPlace('$v'.trim());
    if (!mounted || _ed != ed) return;
    ed.edit(() => ed.put(realm.clone()..entryId = e.id));
  }

  @override
  Future<void> editText(MapText text, {required bool fresh}) async {
    final ed = _ed!;
    if (!_phone) {
      ed.tool = MapTool.text;
      ed.select([text.id]);
      WidgetsBinding.instance.addPostFrameCallback((_) => textFocus.requestFocus());
      return;
    }
    final v = await _askName(context, tr('Schrift'), text.text);
    if (!mounted || _ed != ed) return;
    if (v == null || v.isEmpty) {
      if (fresh) ed.undo();
      return;
    }
    if (ed.item(text.id) case final MapText now) ed.edit(() => ed.put(now.clone()..text = v), merge: 'text:${text.id}');
    ed.endMerge();
  }

  /// Eigenes Bild als Stempel: kommt in den Ordner der Karte, große Bilder werden verkleinert.
  @override
  Future<void> addOwnStamp() async {
    final ed = _ed!;
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Bild wählen'), type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    try {
      final asset = await importStamp(ed, picked.first.name, await picked.first.readAsBytes());
      if (!mounted || _ed != ed) return;
      ed.set.stamp = asset;
      ed.tool = MapTool.stamp;
      ed.notify();
      if (_phone) setState(() => _sheet = null);
    } catch (_) {
      say(tr('Das Bild lässt sich nicht lesen.'));
    }
  }

  // ---- Menü bei Rechtsklick oder langem Drücken ----

  @override
  Future<void> menu(MapItem? x, Offset at, Offset global) async {
    final ed = _ed!, store = _store!;
    PopupMenuItem<String> item(String v, String text, {bool on = true}) => PopupMenuItem(value: v, enabled: on, child: Text(text));
    final many = ed.sel.length > 1;
    final e = x is MapPin && x.entryId != null ? store.entry(x.entryId!) : null;
    final target = x is MapPin ? store.map(x.mapId) : null;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        if (x == null) ...[
          item('pin', tr('Pin setzen')),
          item('paste', tr('Einfügen'), on: ed.set.clip.isNotEmpty),
          item('all', tr('Alles markieren')),
          item('fit', tr('Alles zeigen')),
        ] else if (x is MapPin && !many) ...[
          if (e != null && !e.deleted) item('open', tr('Idee öffnen')),
          if (target != null) item('map', tr('Zur Karte „{0}“', {'0': target.name})),
          item('symbol', tr('Symbol wählen …')),
          item('link', tr('Detailkarte verknüpfen …')),
          item('remove', tr('Pin entfernen')),
        ] else ...[
          if (x is MapText && !many) item('text', tr('Text ändern')),
          if (x is MapRealm && !many) item('realm', x.entryId == null ? tr('Idee verknüpfen …') : tr('Idee ansehen')),
          item('copy', tr('Kopieren')),
          item('dup', tr('Duplizieren')),
          if (x is MapStamp) item('flip', tr('Spiegeln')),
          if (x is MapStamp || x is MapText) item('rot', tr('Drehen (90°)')),
          if (x is MapStamp) CheckedPopupMenuItem(value: 'snap', checked: x.snap, child: Text(tr('An Kacheln ausrichten'))),
          item('front', tr('Ganz nach vorn')),
          item('back', tr('Ganz nach hinten')),
          item('del', tr('Löschen')),
        ],
      ],
    );
    if (!mounted || v == null || _ed != ed) return;
    if (x is MapPin && !many) return _pinAction(v, x, e, target);
    switch (v) {
      case 'pin':
        await placePin(at);
      case 'paste':
        ed.tool = MapTool.select;
        await ed.paste(at: at);
      case 'all':
        ed.tool = MapTool.select;
        ed.selectAll();
      case 'fit':
        _stage?.fit();
      case 'text':
        await editText(x as MapText, fresh: false);
      case 'realm':
        await openRealm(x as MapRealm);
      case 'copy':
        ed.copy();
      case 'dup':
        ed.duplicate();
      case 'flip':
        ed.flipSelected();
      case 'rot':
        ed.changeSelected((s) => s is MapStamp || s is MapText ? ed.rotated(s, ed.posOf(s), 90) : null);
      case 'snap':
        final on = !(x as MapStamp).snap;
        ed.changeSelected((s) => s is MapStamp ? (on ? ed.snapped(s) : (s.clone()..snap = false)) : null);
      case 'front':
        ed.restack(front: true);
      case 'back':
        ed.restack(front: false);
      case 'del':
        ed.deleteSelected();
    }
  }

  // ---- Aufbau ----

  void _command(String v, WorldMap? map) {
    if (v == 'new') {
      unawaited(_newMap());
    } else if (v == 'credits') {
      unawaited(showMapCredits(context));
    } else if (map == null) {
      return;
    } else if (v == 'image') {
      unawaited(_pickImage(map));
    } else if (v == 'noimage') {
      unawaited(_dropImage(map));
    } else if (v == 'rename') {
      unawaited(_rename(map));
    } else if (v == 'png' || v == 'pdf') {
      unawaited(exportMap(context, _ed!, pdf: v == 'pdf'));
    } else if (v == 'delete') {
      unawaited(_delete(map));
    } else if (v == 'fit') {
      _stage?.fit();
    } else if (v == 'style') {
      unawaited(showStyleDialog(context, map.chosenStyle).then((s) => s == null ? null : _setStyle(s)));
    }
  }

  Widget _menuButton(WorldMap? map) => PopupMenuButton<String>(
    tooltip: tr('Mehr'),
    icon: const Icon(Icons.more_vert),
    onSelected: (v) => _command(v, map),
    itemBuilder: (_) {
      PopupMenuItem<String> item(String v, String t) => PopupMenuItem(value: v, child: Text(t));
      return [
        if (_phone && map != null) ...[item('fit', tr('Alles zeigen')), item('style', tr('Stil wählen …'))],
        item('new', tr('Neue Karte')),
        if (map != null) ...[
          item('image', tr('Hintergrundbild wählen')),
          if (map.image != null) item('noimage', tr('Hintergrundbild entfernen')),
          item('rename', tr('Umbenennen')),
          item('png', tr('Als PNG speichern')),
          item('pdf', tr('Als PDF speichern')),
          item('delete', tr('Karte löschen')),
        ],
        const PopupMenuDivider(),
        item('credits', tr('Credits')),
      ];
    },
  );

  Widget _onEditor(MapEditor? ed, Widget Function() build) => ed == null ? build() : ListenableBuilder(listenable: ed, builder: (_, _) => build());

  Widget _header(Palette p, AppStore store, WorldMap? map, MapEditor? ed) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 24, 24, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (widget.onBack != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconButton(tooltip: tr('Zurück (Esc)'), onPressed: _leave, icon: const Icon(Icons.arrow_back)),
              ),
            Expanded(
              child: Text(
                tr('Landkarten'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: p.ink),
              ),
            ),
            if (map != null) ...[
              if (ed != null) _onEditor(ed, () => StyleButton(style: ed.map.chosenStyle, onPick: _setStyle)),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: DropdownButton<String>(
                  value: map.id,
                  underline: const SizedBox.shrink(),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14, color: p.ink),
                  items: [
                    for (final m in {...store.maps, map})
                      DropdownMenuItem(
                        value: m.id,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 170),
                          child: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                  ],
                  onChanged: (v) => v == null ? null : _switchTo(v),
                ),
              ),
            ],
            if (map != null && ed != null)
              _onEditor(
                ed,
                () => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(tooltip: tr('Rückgängig (Strg+Z)'), onPressed: ed.canUndo || ed.points.isNotEmpty ? ed.undo : null, icon: const Icon(Icons.undo)),
                    IconButton(tooltip: tr('Wiederholen (Strg+Umschalt+Z)'), onPressed: ed.canRedo ? ed.redo : null, icon: const Icon(Icons.redo)),
                    const SizedBox(width: 4),
                    SaveSwitch(on: ed.saveMode ?? false, dirty: ed.dirty, compact: false, onChanged: ed.setSaveMode),
                  ],
                ),
              ),
            _menuButton(map),
          ],
        ),
        if (ed != null) ...[
          const SizedBox(height: 4),
          _onEditor(ed, () => Text(toolFace(ed.tool).$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: p.muted))),
          const SizedBox(height: 10),
          _onEditor(
            ed,
            () => Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.backTo != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: OutlinedButton.icon(
                      onPressed: _leave,
                      icon: const Icon(Icons.arrow_back, size: 18),
                      label: Text(tr('Zurück zu „{0}“', {'0': widget.backTo})),
                    ),
                  ),
                for (final t in MapTool.values) _toolButton(p, ed, t),
                ZoomButtons(onZoom: (f) => _stage?.zoomBy(f), onFit: () => _stage?.fit()),
              ],
            ),
          ),
        ],
      ],
    ),
  );

  Widget _toolButton(Palette p, MapEditor ed, MapTool t) {
    final on = ed.tool == t, name = toolFace(t).$2;
    return Tooltip(
      message: '$name (${t.index + 1})',
      waitDuration: const Duration(milliseconds: 600),
      child: Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? p.hover : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: on ? p.accent : Colors.transparent)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              ed.tool = t;
              _focus.requestFocus();
            },
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MapToolIcon(t, color: on ? p.accentText : p.ink),
                  const SizedBox(width: 7),
                  Text(name, style: TextStyle(fontSize: 13, color: on ? p.accentText : p.ink)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Fläche mit der Karte, dazu „Fertig“ und „Abbrechen“, solange eine Linie oder ein Reich entsteht.
  Widget _canvas(Palette p, AppStore store, WorldMap map, MapEditor ed) {
    final path = store.mapImagePath(map);
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          onPointerDown: (_) {
            _focus.requestFocus();
            if (_phone && _hint) setState(() => _hint = false);
          },
          child: MapStage(key: _stageKey, ed: ed, host: this, background: path == null ? null : mapImageProvider(path)),
        ),
        _onEditor(
          ed,
          () => ed.points.isEmpty
              ? const SizedBox.shrink()
              : Align(
                  alignment: _phone ? Alignment.topCenter : Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: _floatBox(
                      p,
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton.icon(onPressed: () => _stage?.finish(), icon: const Icon(Icons.check, size: 18), label: Text(tr('Fertig'))),
                          TextButton.icon(onPressed: () => _stage?.escape(), icon: const Icon(Icons.close, size: 18), label: Text(tr('Abbrechen'))),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _side(Palette p, MapEditor ed) => ColoredBox(
    color: p.ground,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const PageStorageKey('karten-einstellungen'),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: MapPanel(ed: ed, host: this),
          ),
        ),
        Container(
          decoration: BoxDecoration(color: p.card, border: Border(top: BorderSide(color: p.line))),
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
          child: MapLayerList(ed: ed),
        ),
      ],
    ),
  );

  Widget _empty(Palette p, IconData icon, String text, List<Widget> actions) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 48, color: p.muted),
        const SizedBox(height: 12),
        Text(text, style: TextStyle(color: p.muted)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: actions),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    _phone = MediaQuery.sizeOf(context).width < 700;
    final map = _map(store);
    if (map != null) {
      _mapId = map.id;
      if (widget.mapId != map.id) widget.onMap?.call(map.id, step: false);
      _rememberMap(store, map);
    }
    final shown = map != null && (map.image != null || map.isDrawn);
    final ed = map == null ? null : _editor(map);

    final Widget body;
    if (map == null) {
      body = _empty(p, Icons.map_outlined, tr('Noch keine Karte in dieser Welt.'), [
        FilledButton(onPressed: _newMap, child: Text(tr('Karte anlegen'))),
      ]);
    } else if (!shown) {
      body = _empty(p, Icons.image_outlined, tr('Diese Karte hat noch kein Bild.'), [
        FilledButton(onPressed: () => _pickImage(map), child: Text(tr('Bild wählen'))),
        OutlinedButton(
          onPressed: () {
            _setStyle(MapStyle.parchment);
            setState(() {});
          },
          child: Text(tr('Karte zeichnen')),
        ),
      ]);
    } else if (_phone) {
      body = _phoneBody(p, store, map, ed!);
    } else {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _canvas(p, store, map, ed!)),
          VerticalDivider(width: 1, color: p.line),
          SizedBox(width: 260, child: _side(p, ed)),
        ],
      );
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => unawaited(_ed?.saveNow())},
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (_, ev) => shown ? _stage?.key(ev) ?? KeyEventResult.ignored : KeyEventResult.ignored,
        child: Scaffold(
          backgroundColor: p.ground,
          resizeToAvoidBottomInset: !_phone,
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _phone ? _phoneBar(p, store, map, ed) : _header(p, store, map, shown ? ed : null),
                Divider(height: 1, color: p.line),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---- Handy: eine Kopfzeile, schwebende Leiste, Blätter von unten (wie im Storyboard) ----

  Widget _phoneBar(Palette p, AppStore store, WorldMap? map, MapEditor? ed) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 2, 0, 2),
    child: Row(
      children: [
        if (widget.onBack != null) IconButton(tooltip: tr('Zurück'), onPressed: _leave, icon: const Icon(Icons.arrow_back)),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: map == null
                ? Text(tr('Landkarten'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.ink))
                : PopupMenuButton<String>(
                    tooltip: tr('Karte wählen'),
                    onSelected: (v) => v == 'new' ? _command(v, map) : _switchTo(v),
                    itemBuilder: (_) => [
                      for (final m in store.maps) CheckedPopupMenuItem(value: m.id, checked: m.id == map.id, child: Text(m.name)),
                      const PopupMenuDivider(),
                      PopupMenuItem(value: 'new', child: Text(tr('Neue Karte'))),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              map.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.ink),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(Icons.expand_more, size: 20, color: p.ink),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        if (ed != null) _onEditor(ed, () => SaveSwitch(on: ed.saveMode ?? false, dirty: ed.dirty, compact: true, onChanged: ed.setSaveMode)),
        _menuButton(map),
      ],
    ),
  );

  Widget _floatBox(Palette p, Widget child) => Material(
    color: p.card,
    elevation: 4,
    shadowColor: Colors.black38,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.line)),
    child: Padding(padding: const EdgeInsets.all(2), child: child),
  );

  Widget _floatBtn(Palette p, Widget icon, String tip, VoidCallback? onTap, {bool active = false}) => IconButton(
    tooltip: tip,
    onPressed: onTap,
    constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      backgroundColor: active ? p.hover : null,
      foregroundColor: active ? p.accent : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    icon: icon,
  );

  Widget _floatSep(Palette p) => Container(width: 1, height: 24, color: p.line, margin: const EdgeInsets.symmetric(horizontal: 2));

  void _open(_Sheet s) {
    setState(() => _sheet = _sheet == s ? null : s);
    final x = _ed?.one;
    if (_sheet != _Sheet.settings || x == null) return;
    // Das Markierte in den freien Teil über dem Blatt holen.
    final stage = _stage;
    stage?.reveal(_ed!.boundsOfItem(x), stage.view.height * (1 - _sheetFrac));
  }

  Widget _dock(Palette p, MapEditor ed) {
    final tool = MapToolIcon(ed.tool, size: 22, color: p.accent);
    if (_collapsed) return _floatBox(p, _floatBtn(p, tool, tr('Werkzeuge zeigen'), () => setState(() => _collapsed = false)));
    return _floatBox(
      p,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _floatBtn(p, const Icon(Icons.chevron_left), tr('Werkzeuge einklappen'), () => setState(() => _collapsed = true)),
          _floatSep(p),
          _floatBtn(p, tool, tr('Werkzeug: {0}', {'0': toolFace(ed.tool).$2}), () => _open(_Sheet.tools), active: true),
          _floatBtn(p, const Icon(Icons.tune), tr('Einstellungen'), () => _open(_Sheet.settings)),
          _floatBtn(p, const Icon(Icons.layers_outlined), tr('Ebenen'), () => _open(_Sheet.layers)),
          if (ed.tool == MapTool.select)
            _floatBtn(
              p,
              const Icon(Icons.library_add_check_outlined),
              multi ? tr('Mehrfachauswahl aus') : tr('Mehrere auswählen'),
              () => setState(() => multi = !multi),
              active: multi,
            ),
          _floatSep(p),
          _floatBtn(p, const Icon(Icons.undo), tr('Rückgängig'), ed.canUndo || ed.points.isNotEmpty ? ed.undo : null),
          _floatBtn(p, const Icon(Icons.redo), tr('Wiederholen'), ed.canRedo ? ed.redo : null),
        ],
      ),
    );
  }

  /// Aktionen für das Markierte, solange etwas markiert ist.
  Widget _selBar(Palette p, MapEditor ed) => _floatBox(
    p,
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ed.sel.length > 1)
          Padding(
            padding: const EdgeInsets.only(left: 10, right: 4),
            child: Text('${ed.sel.length}', style: TextStyle(fontSize: 13, color: p.muted)),
          ),
        if (ed.one case final MapText t) _floatBtn(p, const Icon(Icons.edit_outlined), tr('Text ändern'), () => editText(t, fresh: false)),
        if (ed.one case final MapPin pin) _floatBtn(p, const Icon(Icons.open_in_new), tr('Öffnen'), () => openPin(pin)),
        if (ed.one case final MapRealm r) _floatBtn(p, const Icon(Icons.link), tr('Idee dazu'), () => openRealm(r)),
        _floatBtn(p, const Icon(Icons.control_point_duplicate), tr('Duplizieren'), ed.duplicate),
        if (ed.selected.any((x) => x is MapStamp)) _floatBtn(p, const Icon(Icons.flip), tr('Spiegeln'), ed.flipSelected),
        _floatBtn(p, const Icon(Icons.delete_outline), tr('Löschen'), ed.deleteSelected),
        _floatSep(p),
        _floatBtn(p, const Icon(Icons.close), tr('Auswahl aufheben'), () {
          multi = false;
          ed.select(const []);
          setState(() {});
        }),
      ],
    ),
  );

  Widget _phoneBody(Palette p, AppStore store, WorldMap map, MapEditor ed) => LayoutBuilder(
    builder: (context, box) {
      final h = box.maxHeight;
      return Stack(
        fit: StackFit.expand,
        children: [
          _canvas(p, store, map, ed),
          _onEditor(ed, () {
            final sheet = _sheet;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (ed.sel.isNotEmpty && ed.points.isEmpty && sheet != _Sheet.tools)
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(padding: const EdgeInsets.all(8), child: _selBar(p, ed)),
                  ),
                if (sheet == null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_hint)
                            IgnorePointer(
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                decoration: BoxDecoration(color: p.ground.withValues(alpha: .92), borderRadius: BorderRadius.circular(16)),
                                child: Text(_phoneHint(ed), textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: p.muted)),
                              ),
                            ),
                          _dock(p, ed),
                        ],
                      ),
                    ),
                  )
                else
                  Align(alignment: Alignment.bottomCenter, child: _sheetBox(p, ed, sheet, h)),
              ],
            );
          }),
        ],
      );
    },
  );

  String _phoneHint(MapEditor ed) => switch (ed.tool) {
    MapTool.land || MapTool.terrain || MapTool.scatter => tr('Ein Finger: zeichnen · zwei Finger: verschieben und zoomen'),
    MapTool.select => tr('Tippen: auswählen · Halten: Menü · zwei Finger: verschieben und zoomen'),
    MapTool.line || MapTool.realm => tr('Punkte antippen, dann „Fertig“ · zwei Finger: verschieben und zoomen'),
    _ => toolFace(ed.tool).$3,
  };

  Widget _sheetBox(Palette p, MapEditor ed, _Sheet sheet, double height) {
    final tools = sheet == _Sheet.tools, panel = MapPanel(ed: ed, host: this, title: false);
    final content = switch (sheet) {
      _Sheet.tools => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: PanelGrid(3, gap: 6, [
          for (final t in MapTool.values)
            Material(
              color: ed.tool == t ? p.hover : Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: ed.tool == t ? p.accent : Colors.transparent)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  ed.tool = t;
                  setState(() {
                    _sheet = null;
                    _hint = true;
                  });
                },
                child: SizedBox(
                  height: 66,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      MapToolIcon(t, size: 24, color: ed.tool == t ? p.accentText : p.ink),
                      const SizedBox(height: 5),
                      Text(toolFace(t).$2, style: TextStyle(fontSize: 13, color: ed.tool == t ? p.accentText : p.ink)),
                    ],
                  ),
                ),
              ),
            ),
        ]),
      ),
      _Sheet.settings => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: panel),
      _Sheet.layers => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), child: MapLayerList(ed: ed, title: false)),
    };
    final bar = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: tools ? null : (d) => setState(() => _sheetFrac = (_sheetFrac - d.delta.dy / height).clamp(.25, .92)),
      child: SizedBox(
        height: 48,
        child: Stack(
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 8),
                decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Positioned.fill(
              top: 8,
              left: 16,
              right: 4,
              child: Row(
                children: [
                  Expanded(
                    child: switch (sheet) {
                      _Sheet.tools => PanelTitle(tr('Werkzeug')),
                      _Sheet.settings => panel.heading(context),
                      _Sheet.layers => PanelTitle(tr('Ebenen')),
                    },
                  ),
                  if (!tools)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('Werkzeug wechseln'),
                      onPressed: () => setState(() => _sheet = _Sheet.tools),
                      icon: const Icon(Icons.construction, size: 20),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('Schließen'),
                    onPressed: () => setState(() => _sheet = null),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Material(
      color: p.card,
      elevation: 8,
      shadowColor: Colors.black45,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        // Tastatur (Filter, Maßstab): das Blatt rückt darüber.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom.clamp(0, height * .5)),
        child: tools
            ? Column(mainAxisSize: MainAxisSize.min, children: [bar, content])
            : SizedBox(
                height: height * _sheetFrac,
                child: Column(children: [bar, Expanded(child: content)]),
              ),
      ),
    );
  }
}

Future<String?> _askName(BuildContext context, String title, String current) {
  final c = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('OK'))),
      ],
    ),
  );
}

/// Vorschau beim Antippen eines Pins oder Reichs: die Idee wie im Lexikon.
class _Preview extends StatelessWidget {
  const _Preview({required this.entry, required this.target, this.pin = true});
  final Entry? entry;
  final WorldMap? target;
  final bool pin;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final e = entry;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: size.width < 760 ? size.width : 680,
        height: size.height * .8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: e == null || e.deleted
                  ? Center(child: Text(tr('Die Idee zu diesem Pin gibt es nicht mehr.')))
                  : LexiconReader(entryId: e.id, onOpen: (x) => openEntry(context, x)),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (pin) ...[
                    TextButton(onPressed: () => Navigator.pop(context, 'remove'), child: Text(tr('Pin entfernen'))),
                    TextButton(onPressed: () => Navigator.pop(context, 'symbol'), child: Text(tr('Symbol wählen …'))),
                  ],
                  if (target != null)
                    OutlinedButton.icon(
                      onPressed: () => Navigator.pop(context, 'map'),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: Text(tr('Zur Karte „{0}“', {'0': target!.name})),
                    ),
                  if (e != null && !e.deleted) FilledButton(onPressed: () => Navigator.pop(context, 'open'), child: Text(tr('Idee öffnen'))),
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Schließen'))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Idee wählen: bestehende (Entry), neuer Ort (String, mit [create]) oder Detailkarte (WorldMap, mit [maps]).
class _IdeaPicker extends StatefulWidget {
  const _IdeaPicker({required this.title, required this.map, this.create = false, this.maps = false, this.name = ''});
  final String title, name;
  final WorldMap map;
  final bool create, maps;

  @override
  State<_IdeaPicker> createState() => _IdeaPickerState();
}

class _IdeaPickerState extends State<_IdeaPicker> {
  String q = '';
  late final name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final onMap = {for (final x in widget.map.pins) ?x.entryId};
    final list =
        store
            .worldEntries()
            .where((e) => !onMap.contains(e.id) && !e.isEmpty)
            .where((e) => matchesQuery(store.searchText(e), q))
            .toList()
          // Orte zuerst.
          ..sort((a, b) => (a.typeId == 'ort' ? 0 : 1).compareTo(b.typeId == 'ort' ? 0 : 1));
    final others = widget.maps ? store.maps.where((m) => m.id != widget.map.id).toList() : const <WorldMap>[];
    void create() {
      if (name.text.trim().isNotEmpty) Navigator.pop(context, name.text.trim());
    }

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 440,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.create) ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: name,
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: tr('Name des neuen Orts'),
                        prefixIcon: const Icon(Icons.add_location_alt_outlined),
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => create(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(onPressed: name.text.trim().isEmpty ? null : create, child: Text(tr('Neuen Ort erstellen'))),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                child: Text(
                  widget.maps ? tr('Oder eine bestehende Idee oder Karte wählen:') : tr('Oder eine bestehende Idee wählen:'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted),
                ),
              ),
            ],
            TextField(
              autofocus: !widget.create,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Ideen durchsuchen …')),
              onChanged: (v) => setState(() => q = v.trim()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  for (final m in others.where((m) => q.isEmpty || m.name.toLowerCase().contains(q.toLowerCase())))
                    ListTile(
                      leading: const Icon(Icons.map_outlined),
                      title: Text(m.name),
                      subtitle: Text(tr('Detailkarte')),
                      onTap: () => Navigator.pop(context, m),
                    ),
                  for (final e in list)
                    ListTile(
                      leading: EntryAvatar(entry: e, size: 28),
                      title: Text(e.title.isEmpty ? tr('Ohne Titel') : e.title),
                      subtitle: Text(store.typeOf(e)?.name ?? store.category(e.categoryId)?.name ?? ''),
                      onTap: () => Navigator.pop(context, e),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen')))],
    );
  }
}

/// Größte Kantenlänge, mit der ein Kartenbild im Arbeitsspeicher gehalten wird. Größere Bilder werden
/// beim Laden verkleinert (die Datei selbst bleibt unverändert, Pins behalten ihre Lage).
const mapImageMaxSide = 4096;

/// Bildquelle einer Landkarte: sehr große Bilder werden verkleinert geladen (spart viel Arbeitsspeicher,
/// z. B. 8000 × 8000 Pixel: 64 statt 256 MB), kleinere unverändert.
ImageProvider mapImageProvider(String path) => ResizeImage(FileImage(File(path)),
    width: mapImageMaxSide, height: mapImageMaxSide, policy: ResizeImagePolicy.fit);
