import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../map_assets.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'lexicon.dart';
import 'storyboard.dart' show SaveSwitch;
import 'symbols_ui.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Landkarten einer Welt (ab 1.21.0): ein Bild, darauf Pins zu Ideen (meist Orte) oder zu
/// Detailkarten. Antippen eines Pins zeigt die Idee als Vorschau.
/// Wunsch, eine bestimmte Karte zu zeigen (z. B. aus „Liegt auf“ in einer Idee).
final mapRequest = ValueNotifier<String?>(null);

class WorldMapsPage extends StatefulWidget {
  const WorldMapsPage({super.key, this.mapId, this.onBack});

  /// Zurück zum Storyboard (Knopf links neben dem Titel).
  final VoidCallback? onBack;

  /// Zuerst gezeigte Karte.
  final String? mapId;

  @override
  State<WorldMapsPage> createState() => _WorldMapsPageState();
}

class _WorldMapsPageState extends State<WorldMapsPage> {
  late String? _mapId = widget.mapId;

  @override
  void didUpdateWidget(WorldMapsPage old) {
    super.didUpdateWidget(old);
    if (widget.mapId != old.mapId && widget.mapId != null) {
      _trail.clear();
      _mapId = widget.mapId;
      _fitted = null;
    }
  }

  /// Karten, von denen aus über Pins hierher gesprungen wurde („Zurück“).
  final List<String> _trail = [];
  Offset pan = Offset.zero;
  double zoom = 1;
  bool _placing = false;

  // Stempel-Modus (ab 1.23.0): Stempel wählen, auf die Karte tippen, ziehen, Größe ändern.
  bool _stamping = false;
  String? _stampAsset;
  MapStamp? _stampSel;
  MapStamp? _stampDrag;
  Offset _dragRaw = Offset.zero;
  String _stampQuery = '';

  // Speichern-Schalter und Rückgängig (ab 1.24.0), wie im Storyboard: Änderungen an Pins und
  // Stempeln bleiben im Speicher und werden beim Verlassen der Karte gespeichert oder verworfen.
  bool? _saveMode;
  String? _editId;
  Map<String, dynamic>? _original;
  final List<Map<String, dynamic>> _undo = [];
  AppStore? _store;

  bool _dirtyFor(WorldMap m) => _editId == m.id;

  static Map<String, dynamic> _content(WorldMap m) => {
    'pins': [for (final x in m.pins) x.toJson()],
    'stamps': [for (final x in m.stamps) x.toJson()],
  };

  static void _restore(WorldMap m, Map<String, dynamic> j) {
    m.pins = [for (final x in j['pins'] as List) ?MapPin.fromJson(x)];
    m.stamps = [for (final x in j['stamps'] as List) ?MapStamp.fromJson(x)];
  }

  /// Vor jeder Änderung an Pins/Stempeln: Stand für „Rückgängig“ merken.
  void _before(WorldMap m) {
    if (_editId != m.id) {
      unawaited(_finish());
      _editId = m.id;
      _original = _content(m);
      _undo.clear();
    }
    _undo.add(_content(m));
    if (_undo.length > 100) _undo.removeAt(0);
  }

  /// Nach einer Änderung: Schalter geht beim ersten Mal an.
  void _changed() {
    _saveMode ??= true;
    if (mounted) setState(() {});
  }

  void _undoLast(WorldMap m) {
    if (_editId != m.id || _undo.isEmpty) return;
    setState(() {
      _restore(m, _undo.removeLast());
      _stampSel = null;
    });
  }

  /// Sofort speichern (Strg+S), die Karte bleibt in Bearbeitung.
  Future<void> _saveNow(WorldMap m) async {
    if (_editId != m.id) return;
    await _store?.saveMap(m);
    _original = _content(m);
    setState(() => _saveMode = true);
  }

  /// Karte verlassen: speichern oder (Schalter aus) auf den Stand beim Öffnen zurücksetzen.
  Future<void> _finish() async {
    final store = _store, id = _editId, orig = _original;
    final save = _saveMode != false;
    _editId = null;
    _original = null;
    _undo.clear();
    _saveMode = null;
    if (store == null || id == null) return;
    final m = store.map(id);
    if (m == null) return;
    if (save) {
      await store.saveMap(m);
    } else if (orig != null) {
      _restore(m, orig);
    }
  }

  @override
  void dispose() {
    unawaited(_finish());
    super.dispose();
  }

  /// Ausrichten an den Kacheln: Größe auf ganze Kacheln runden, linke obere Ecke auf eine Kachelkante.
  /// Gibt Mitte (0..1) und Größe zurück.
  (Offset, double) _snapped(WorldMap m, Size img, Offset at, double size) {
    final cell = 1 / m.gridCols;
    final n = (size / cell).round().clamp(1, m.gridCols);
    final sz = n * cell;
    final ratio = img.width / img.height;
    final cellY = cell * ratio;
    final halfX = sz / 2, halfY = sz * ratio / 2;
    final x = ((at.dx - halfX) / cell).round() * cell + halfX;
    final y = ((at.dy - halfY) / cellY).round() * cellY + halfY;
    return (Offset(x.clamp(0, 1).toDouble(), y.clamp(0, 1).toDouble()), sz);
  }

  bool get _snapNew => _store?.prefs.getBool('mapSnap') ?? false;

  // Bildgröße je Bildpfad (Pins sind relativ zum Bild gespeichert).
  final Map<String, Size> _sizes = {};
  String? _fitted;
  Size _view = Size.zero;

  // Zeiger
  final Map<int, Offset> _pointers = {};
  MapPin? _drag;
  Offset? _downAt;
  bool _moved = false;
  double? _pinchStart;
  double _zoomStart = 1;

  static const _pin = 34.0;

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

  void _loadSize(String path) {
    if (_sizes.containsKey(path)) return;
    _sizes[path] = Size.zero;
    // Nur die Abmessungen aus dem Dateikopf lesen, ohne das ganze Bild zu entpacken.
    () async {
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? desc;
      try {
        buffer = await ui.ImmutableBuffer.fromFilePath(path);
        desc = await ui.ImageDescriptor.encoded(buffer);
        final size = Size(desc.width.toDouble(), desc.height.toDouble());
        if (mounted) setState(() => _sizes[path] = size);
      } catch (_) {
        // Bild nicht lesbar: bleibt leer.
      } finally {
        desc?.dispose();
        buffer?.dispose();
      }
    }();
  }

  /// Karte so einpassen, dass sie ganz zu sehen ist.
  void _fit(Size img) {
    if (_view.isEmpty || img.isEmpty) return;
    zoom = ((_view.width - 32) / img.width).clamp(.05, 8).toDouble();
    final zh = ((_view.height - 32) / img.height).clamp(.05, 8).toDouble();
    if (zh < zoom) zoom = zh;
    pan = Offset((_view.width - img.width * zoom) / 2, (_view.height - img.height * zoom) / 2);
  }

  Offset _toImage(Offset local, Size img) => Offset((local.dx - pan.dx) / zoom / img.width, (local.dy - pan.dy) / zoom / img.height);
  Offset _toLocal(MapPin m, Size img) => pan + Offset(m.x * img.width, m.y * img.height) * zoom;

  MapStamp? _hitStamp(WorldMap m, Size img, Offset local) {
    for (final s in m.stamps.reversed) {
      final c = pan + Offset(s.x * img.width, s.y * img.height) * zoom;
      final half = s.size * img.width * zoom / 2;
      if ((local.dx - c.dx).abs() <= half && (local.dy - c.dy).abs() <= half) return s;
    }
    return null;
  }

  MapPin? _hit(WorldMap m, Size img, Offset local) {
    for (final x in m.pins.reversed) {
      final c = _toLocal(x, img) - const Offset(0, _pin / 2);
      if ((c - local).distance <= _pin / 2 + 6) return x;
    }
    return null;
  }

  void _show(String id, {bool remember = true}) {
    if (_editId != null && _editId != id) unawaited(_finish());
    setState(() {
      if (remember && _mapId != null && _mapId != id) _trail.add(_mapId!);
      _mapId = id;
      _fitted = null;
      _placing = false;
      _stampSel = null;
    });
  }

  Future<void> _newMap(AppStore store) async {
    await _finish();
    if (!mounted) return;
    final name = await _askName(context, tr('Neue Karte'), '');
    if (name == null || !mounted) return;
    final source = await showDialog<Object>(context: context, builder: (_) => const _MapSourcePicker());
    if (source == null || !mounted) return;
    final WorldMap m;
    if (source == 'file') {
      final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
      if (!mounted) return;
      m = await store.createMap(name, picked.isEmpty ? null : picked.first);
    } else {
      final parchment = source == 'sample' ? parchments.first : source as Parchment;
      final bytes = (await rootBundle.load(parchment.asset)).buffer.asUint8List();
      m = await store.createMap(name, null);
      await store.setMapImageBytes(m, parchment.file, bytes);
      await store.saveMap(m);
    }
    if (source == 'sample') {
      m.stamps.addAll([for (final (a, x, y, size) in sampleStamps) MapStamp(id: store.newId(), asset: a, x: x, y: y, size: size)]);
      await store.saveMap(m);
    }
    if (!mounted) return;
    _show(m.id);
  }

  Future<void> _pickPinSymbol(AppStore store, WorldMap m, MapPin pin) async {
    final v = await showSymbolPicker(context, current: pin.symbol);
    if (v == null) return;
    _before(m);
    pin.symbol = v.isEmpty ? null : v;
    _changed();
  }

  void _toggleStamping() => setState(() {
    _stamping = !_stamping;
    _placing = false;
    _stampSel = null;
    _stampAsset ??= mapStamps.first.id;
  });

  void _changeStamp(
    WorldMap m,
    Size img, {
    MapStamp? stamp,
    double? factor,
    bool remove = false,
    bool rotate = false,
    bool toggleSnap = false,
  }) {
    final s = stamp ?? _stampSel;
    if (s == null) return;
    _before(m);
    setState(() {
      if (remove) {
        m.stamps.remove(s);
        if (_stampSel == s) _stampSel = null;
      } else if (factor != null) {
        if (s.snap) {
          // Ausgerichtete Stempel wachsen/schrumpfen um ganze Kacheln.
          final cells = (s.size * m.gridCols).round() + (factor > 1 ? 1 : -1);
          final (at, sz) = _snapped(m, img, Offset(s.x, s.y), cells.clamp(1, m.gridCols) / m.gridCols);
          s
            ..x = at.dx
            ..y = at.dy
            ..size = sz;
        } else {
          s.size = (s.size * factor).clamp(.01, .5).toDouble();
        }
      } else if (rotate) {
        s.rot = (s.rot + 1) % 4;
      } else if (toggleSnap) {
        s.snap = !s.snap;
        if (s.snap) {
          final (at, sz) = _snapped(m, img, Offset(s.x, s.y), s.size);
          s
            ..x = at.dx
            ..y = at.dy
            ..size = sz;
        }
      }
    });
    _changed();
  }

  Future<void> _stampMenu(WorldMap m, Size img, MapStamp st, Offset global) async {
    setState(() => _stampSel = st);
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        PopupMenuItem(value: 'rot', child: Text(tr('Drehen (90°)'))),
        CheckedPopupMenuItem(value: 'snap', checked: st.snap, child: Text(tr('An Kacheln ausrichten'))),
        PopupMenuItem(value: 'big', child: Text(tr('Größer'))),
        PopupMenuItem(value: 'small', child: Text(tr('Kleiner'))),
        PopupMenuItem(value: 'del', child: Text(tr('Löschen'))),
      ],
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'rot':
        _changeStamp(m, img, stamp: st, rotate: true);
      case 'snap':
        _changeStamp(m, img, stamp: st, toggleSnap: true);
      case 'big':
        _changeStamp(m, img, stamp: st, factor: 1.25);
      case 'small':
        _changeStamp(m, img, stamp: st, factor: 1 / 1.25);
      case 'del':
        _changeStamp(m, img, stamp: st, remove: true);
    }
  }

  Future<void> _replaceImage(AppStore store, WorldMap m) async {
    await _finish();
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    final old = store.mapImagePath(m);
    await store.setMapImage(m, picked.first);
    if (old != null) {
      unawaited(mapImageProvider(old).evict());
      _sizes.remove(old);
    }
    _sizes.remove(store.mapImagePath(m));
    _fitted = null;
    await store.saveMap(m);
  }

  /// Pin an [at] (0..1) setzen: Ort anlegen, Idee wählen oder Detailkarte verknüpfen.
  Future<void> _placePin(AppStore store, WorldMap m, Offset at) async {
    setState(() => _placing = false);
    final choice = await showDialog<Object>(
      context: context,
      builder: (_) => _PinPicker(map: m),
    );
    if (!mounted || choice == null) return;
    final pin = MapPin(id: store.newId(), x: at.dx.clamp(0, 1), y: at.dy.clamp(0, 1));
    if (choice is Entry) {
      pin.entryId = choice.id;
    } else if (choice is WorldMap) {
      pin.mapId = choice.id;
      pin.label = choice.name;
    } else if (choice is String && choice.trim().isNotEmpty) {
      pin.entryId = (await _createPlace(store, choice.trim())).id;
    } else {
      return;
    }
    _before(m);
    m.pins.add(pin);
    _changed();
  }

  /// Neuer Ort in der gewählten Welt: in die Kategorie, in der schon die meisten Orte liegen.
  Future<Entry> _createPlace(AppStore store, String name) async {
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

  /// Antippen eines Pins: Vorschau der Idee bzw. Sprung zur Detailkarte.
  Future<void> _tapPin(AppStore store, WorldMap m, MapPin pin) async {
    final e = pin.entryId == null ? null : store.entry(pin.entryId!);
    final target = pin.mapId == null ? null : store.map(pin.mapId);
    if ((e == null || e.deleted) && target != null) {
      _show(target.id);
      return;
    }
    final v = await showDialog<String>(
      context: context,
      builder: (c) => _PinPreview(entry: e, target: target),
    );
    if (!mounted || v == null) return;
    if (v == 'open' && e != null) {
      await openEntry(context, e);
    } else if (v == 'map' && target != null) {
      _show(target.id);
    } else if (v == 'symbol') {
      await _pickPinSymbol(store, m, pin);
    } else if (v == 'remove') {
      _before(m);
      m.pins.remove(pin);
      _changed();
    }
  }

  Future<void> _pinMenu(AppStore store, WorldMap m, MapPin pin, Offset global) async {
    final e = pin.entryId == null ? null : store.entry(pin.entryId!);
    final target = pin.mapId == null ? null : store.map(pin.mapId);
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        if (e != null) PopupMenuItem(value: 'open', child: Text(tr('Idee öffnen'))),
        if (target != null) PopupMenuItem(value: 'map', child: Text(tr('Zur Karte „{0}“', {'0': target.name}))),
        PopupMenuItem(value: 'symbol', child: Text(tr('Symbol wählen …'))),
        PopupMenuItem(value: 'link', child: Text(tr('Detailkarte verknüpfen …'))),
        PopupMenuItem(value: 'remove', child: Text(tr('Pin entfernen'))),
      ],
    );
    if (!mounted || v == null) return;
    if (v == 'open' && e != null) {
      await openEntry(context, e);
    } else if (v == 'map' && target != null) {
      _show(target.id);
    } else if (v == 'symbol') {
      await _pickPinSymbol(store, m, pin);
    } else if (v == 'link') {
      final others = store.maps.where((x) => x.id != m.id).toList();
      final picked = await showDialog<WorldMap>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(tr('Detailkarte verknüpfen …')),
          children: [
            if (others.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(tr('Keine weitere Karte in dieser Welt.'))),
            for (final o in others) SimpleDialogOption(onPressed: () => Navigator.pop(c, o), child: Text(o.name)),
          ],
        ),
      );
      if (picked != null) {
        _before(m);
        pin.mapId = picked.id;
        _changed();
      }
    } else if (v == 'remove') {
      _before(m);
      m.pins.remove(pin);
      _changed();
    }
  }

  void _down(PointerDownEvent ev, WorldMap m, Size img) {
    _pointers[ev.pointer] = ev.localPosition;
    if (_pointers.length == 2) {
      _drag = null;
      final pts = _pointers.values.toList();
      _pinchStart = (pts[0] - pts[1]).distance;
      _zoomStart = zoom;
      return;
    }
    _downAt = ev.localPosition;
    _moved = false;
    if (_stamping) {
      _drag = null;
      _stampDrag = ev.buttons == kSecondaryMouseButton ? null : _hitStamp(m, img, ev.localPosition);
      if (_stampDrag != null) _dragRaw = Offset(_stampDrag!.x, _stampDrag!.y);
      return;
    }
    _drag = ev.buttons == kSecondaryMouseButton || _placing ? null : _hit(m, img, ev.localPosition);
  }

  void _move(PointerMoveEvent ev, WorldMap m, Size img) {
    final last = _pointers[ev.pointer];
    if (last == null) return;
    _pointers[ev.pointer] = ev.localPosition;
    if (_pointers.length >= 2 && _pinchStart != null) {
      final pts = _pointers.values.toList();
      final d = (pts[0] - pts[1]).distance;
      final mid = (pts[0] + pts[1]) / 2;
      final before = (mid - pan) / zoom;
      setState(() {
        zoom = (_zoomStart * d / _pinchStart!).clamp(.05, 8).toDouble();
        pan = mid - before * zoom;
      });
      return;
    }
    if (_downAt != null && !_moved && (ev.localPosition - _downAt!).distance > 6) {
      _moved = true;
      if (_stampDrag != null || _drag != null) _before(m);
    }
    if (!_moved) return;
    final delta = ev.localPosition - last;
    setState(() {
      if (_stampDrag != null) {
        final st = _stampDrag!;
        _dragRaw = Offset(
          (_dragRaw.dx + delta.dx / zoom / img.width).clamp(0, 1).toDouble(),
          (_dragRaw.dy + delta.dy / zoom / img.height).clamp(0, 1).toDouble(),
        );
        final at = st.snap ? _snapped(m, img, _dragRaw, st.size).$1 : _dragRaw;
        st
          ..x = at.dx
          ..y = at.dy;
        _stampSel = st;
      } else if (_drag != null) {
        _drag!
          ..x = (_drag!.x + delta.dx / zoom / img.width).clamp(0, 1).toDouble()
          ..y = (_drag!.y + delta.dy / zoom / img.height).clamp(0, 1).toDouble();
      } else {
        pan += delta;
      }
    });
  }

  void _up(PointerEvent ev, AppStore store, WorldMap m, Size img) {
    _pointers.remove(ev.pointer);
    if (_pointers.length < 2) _pinchStart = null;
    final drag = _drag;
    _drag = null;
    final stampDrag = _stampDrag;
    _stampDrag = null;
    if ((drag != null || stampDrag != null) && _moved) {
      _changed();
    } else if (_stamping && ev is PointerUpEvent && !_moved && _downAt != null) {
      final hit = _hitStamp(m, img, ev.localPosition);
      final raw = _toImage(ev.localPosition, img);
      if (hit != null && _secondary) {
        _stampMenu(m, img, hit, ev.position);
      } else if (hit != null) {
        setState(() => _stampSel = hit == _stampSel ? null : hit);
      } else if (_secondary) {
        setState(() => _stampSel = null);
      } else if (_stampAsset != null && raw.dx >= 0 && raw.dx <= 1 && raw.dy >= 0 && raw.dy <= 1) {
        final snap = _snapNew;
        final (at, size) = snap ? _snapped(m, img, raw, _lastStampSize) : (raw, _lastStampSize);
        final st = MapStamp(id: store.newId(), asset: _stampAsset!, x: at.dx, y: at.dy, size: size, snap: snap);
        _before(m);
        setState(() {
          m.stamps.add(st);
          _stampSel = st;
        });
        _changed();
      } else {
        setState(() => _stampSel = null);
      }
    } else if (ev is PointerUpEvent && !_moved && _downAt != null) {
      final pin = _placing ? null : _hit(m, img, ev.localPosition);
      if (pin != null) {
        if (_secondary) {
          _pinMenu(store, m, pin, ev.position);
        } else {
          _tapPin(store, m, pin);
        }
      } else if (_placing) {
        final at = _toImage(ev.localPosition, img);
        if (at.dx >= 0 && at.dx <= 1 && at.dy >= 0 && at.dy <= 1) _placePin(store, m, at);
      }
    }
    _secondary = false;
    _downAt = null;
  }

  bool _secondary = false;

  double get _lastStampSize => _stampSel?.size ?? .08;

  void _wheel(PointerSignalEvent ev) {
    if (ev is! PointerScrollEvent) return;
    final before = (ev.localPosition - pan) / zoom;
    setState(() {
      zoom = (zoom * (ev.scrollDelta.dy > 0 ? .9 : 1.1)).clamp(.05, 8).toDouble();
      pan = ev.localPosition - before * zoom;
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    _store = store;
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final map = _map(store);
    if (map != null) {
      _mapId = map.id;
      _rememberMap(store, map);
    }
    final maps = store.maps;
    final path = map == null ? null : store.mapImagePath(map);
    if (path != null) _loadSize(path);
    final img = path == null ? Size.zero : (_sizes[path] ?? Size.zero);
    final back = _trail.isEmpty ? null : store.map(_trail.last);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (widget.onBack != null)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: IconButton(tooltip: tr('Zurück (Esc)'), onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
                ),
              Expanded(
                child: Text(
                  tr('Landkarten'),
                  style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink),
                ),
              ),
              if (maps.length > 1)
                DropdownButton<String>(
                  value: map?.id,
                  underline: const SizedBox.shrink(),
                  items: [for (final m in maps) DropdownMenuItem(value: m.id, child: Text(m.name))],
                  onChanged: (v) {
                    if (v == null) return;
                    _trail.clear();
                    _show(v, remember: false);
                  },
                ),
              if (map != null) ...[
                IconButton(
                  tooltip: tr('Rückgängig (Strg+Z)'),
                  onPressed: _dirtyFor(map) && _undo.isNotEmpty ? () => _undoLast(map) : null,
                  icon: const Icon(Icons.undo),
                ),
                SaveSwitch(on: _saveMode ?? false, dirty: _dirtyFor(map), compact: narrow, onChanged: (v) => setState(() => _saveMode = v)),
              ],
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert),
                onSelected: (v) async {
                  if (v == 'new') {
                    await _newMap(store);
                  } else if (v == 'credits') {
                    await showMapCredits(context);
                  } else if (v == 'image' && map != null) {
                    await _replaceImage(store, map);
                  } else if (v == 'rename' && map != null) {
                    await _finish();
                    if (!context.mounted) return;
                    final name = await _askName(context, tr('Umbenennen'), map.name);
                    if (name != null && name.isNotEmpty) {
                      map.name = name;
                      await store.saveMap(map);
                    }
                  } else if (v == 'delete' && map != null) {
                    await _finish();
                    if (!context.mounted) return;
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text(tr('Karte löschen?')),
                        content: Text(tr('Bild und Pins von „{0}“ werden gelöscht. Die Ideen bleiben.', {'0': map.name})),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
                          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await store.deleteMap(map);
                      _trail.remove(map.id);
                      setState(() => _mapId = null);
                    }
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'new', child: Text(tr('Neue Karte'))),
                  if (map != null) PopupMenuItem(value: 'image', child: Text(tr('Bild ersetzen'))),
                  if (map != null) PopupMenuItem(value: 'rename', child: Text(tr('Umbenennen'))),
                  if (map != null) PopupMenuItem(value: 'delete', child: Text(tr('Karte löschen'))),
                  const PopupMenuDivider(),
                  PopupMenuItem(value: 'credits', child: Text(tr('Credits'))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _stamping
                ? tr('Stempel wählen und auf die Karte tippen. Stempel antippen zum Auswählen, ziehen zum Verschieben.')
                : tr('Pin antippen für Vorschau, ziehen zum Verschieben, Rechtsklick für Menü.'),
            style: TextStyle(fontSize: 13, color: p.muted),
          ),
          if (map != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (back != null)
                  OutlinedButton.icon(
                    onPressed: () => _show(_trail.removeLast(), remember: false),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: Text(tr('Zurück zu „{0}“', {'0': back.name})),
                  ),
                if (map.image != null && !_stamping)
                  _placing
                      ? FilledButton.icon(
                          onPressed: () => setState(() => _placing = false),
                          icon: const Icon(Icons.close, size: 18),
                          label: Text(tr('Auf die Karte tippen …')),
                        )
                      : FilledButton.tonalIcon(
                          onPressed: () => setState(() => _placing = true),
                          icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                          label: Text(tr('Pin setzen')),
                        ),
                if (map.image != null && !_placing)
                  _stamping
                      ? FilledButton.icon(
                          onPressed: _toggleStamping,
                          icon: const Icon(Icons.check, size: 18),
                          label: Text(tr('Stempel fertig')),
                        )
                      : OutlinedButton.icon(
                          onPressed: _toggleStamping,
                          icon: const Icon(Icons.approval_outlined, size: 18),
                          label: Text(tr('Stempel')),
                        ),
                if (_stamping) ...[
                  Tooltip(
                    message: tr('Neue Stempel an den Kacheln ausrichten. Pro Stempel: Rechtsklick.'),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('An Kacheln ausrichten'), style: TextStyle(fontSize: 13, color: p.ink)),
                        const SizedBox(width: 4),
                        Switch(
                          value: _snapNew,
                          onChanged: (v) async {
                            await store.prefs.setBool('mapSnap', v);
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  if (_snapNew)
                    DropdownButton<int>(
                      value: const [10, 20, 30, 40, 60].contains(map.gridCols) ? map.gridCols : 20,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final n in const [10, 20, 30, 40, 60])
                          DropdownMenuItem(
                            value: n,
                            child: Text(tr('{0} Kacheln breit', {'0': n}), style: TextStyle(fontSize: 13, color: p.ink)),
                          ),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        map.gridCols = v;
                        unawaited(store.saveMap(map));
                        setState(() {});
                      },
                    ),
                ],
                if (_stamping && _stampSel != null) ...[
                  IconButton(
                    tooltip: tr('Kleiner'),
                    onPressed: () => _changeStamp(map, img, factor: 1 / 1.25),
                    icon: const Icon(Icons.remove),
                  ),
                  IconButton(tooltip: tr('Größer'), onPressed: () => _changeStamp(map, img, factor: 1.25), icon: const Icon(Icons.add)),
                  IconButton(
                    tooltip: tr('Drehen (90°)'),
                    onPressed: () => _changeStamp(map, img, rotate: true),
                    icon: const Icon(Icons.rotate_right),
                  ),
                  IconButton(
                    tooltip: tr('Stempel löschen (Entf)'),
                    onPressed: () => _changeStamp(map, img, remove: true),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
                if (map.image != null)
                  IconButton(
                    tooltip: tr('Alles zeigen'),
                    onPressed: () => setState(() => _fit(img)),
                    icon: const Icon(Icons.fit_screen_outlined),
                  ),
              ],
            ),
          ],
        ],
      ),
    );

    Widget body;
    if (map == null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.map_outlined, size: 48, color: p.muted),
            const SizedBox(height: 12),
            Text(tr('Noch keine Karte in dieser Welt.'), style: TextStyle(color: p.muted)),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => _newMap(store), child: Text(tr('Karte anlegen'))),
          ],
        ),
      );
    } else if (path == null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.image_outlined, size: 48, color: p.muted),
            const SizedBox(height: 12),
            Text(tr('Diese Karte hat noch kein Bild.'), style: TextStyle(color: p.muted)),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => _replaceImage(store, map), child: Text(tr('Bild wählen'))),
          ],
        ),
      );
    } else if (img.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = LayoutBuilder(
        builder: (context, c) {
          _view = c.biggest;
          final key = '${map.id}|$path';
          if (_fitted != key) {
            _fitted = key;
            _fit(img);
          }
          return ClipRect(
            child: MouseRegion(
              cursor: _placing ? SystemMouseCursors.precise : MouseCursor.defer,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  _secondary = e.buttons == kSecondaryMouseButton;
                  _down(e, map, img);
                },
                onPointerMove: (e) => _move(e, map, img),
                onPointerUp: (e) => _up(e, store, map, img),
                onPointerCancel: (e) => _up(e, store, map, img),
                onPointerSignal: _wheel,
                child: Stack(
                  children: [
                    Positioned(
                      left: pan.dx,
                      top: pan.dy,
                      width: img.width * zoom,
                      height: img.height * zoom,
                      child: IgnorePointer(
                        child: Image(image: mapImageProvider(path), fit: BoxFit.fill, filterQuality: FilterQuality.medium, gaplessPlayback: true),
                      ),
                    ),
                    if (_stamping && (_snapNew || (_stampSel?.snap ?? false)))
                      Positioned(
                        left: pan.dx,
                        top: pan.dy,
                        width: img.width * zoom,
                        height: img.height * zoom,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _GridPainter(cell: img.width * zoom / map.gridCols, color: p.accent),
                          ),
                        ),
                      ),
                    for (final st in map.stamps) _stampWidget(p, st, img),
                    for (final pin in map.pins) _pinWidget(store, p, pin, img),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    if (_stamping && map != null && path != null) {
      final panel = _StampPanel(
        selected: _stampAsset,
        query: _stampQuery,
        onQuery: (q) => setState(() => _stampQuery = q),
        onPick: (id) => setState(() => _stampAsset = id),
      );
      body = narrow
          ? Column(
              children: [
                Expanded(child: body),
                Divider(height: 1, color: p.line),
                SizedBox(height: 220, child: panel),
              ],
            )
          : Row(
              children: [
                Expanded(child: body),
                VerticalDivider(width: 1, color: p.line),
                SizedBox(width: 260, child: panel),
              ],
            );
    }

    return CallbackShortcuts(
      bindings: {
        if (map != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => _undoLast(map),
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _saveNow(map),
          const SingleActivator(LogicalKeyboardKey.delete): () {
            if (_stamping && _stampSel != null && path != null) _changeStamp(map, img, remove: true);
          },
          const SingleActivator(LogicalKeyboardKey.keyR): () {
            if (_stamping && _stampSel != null && path != null) _changeStamp(map, img, rotate: true);
          },
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.ground,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Divider(height: 1, color: p.line),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stampWidget(Palette p, MapStamp st, Size img) {
    final asset = stampById(st.asset);
    final side = st.size * img.width * zoom;
    final c = pan + Offset(st.x * img.width, st.y * img.height) * zoom;
    final selected = _stamping && st == _stampSel;
    return Positioned(
      left: c.dx - side / 2,
      top: c.dy - side / 2,
      width: side,
      height: side,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: selected ? Border.all(color: p.accent, width: 2) : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: asset == null
              ? const SizedBox.shrink()
              : RotatedBox(
                  quarterTurns: st.rot,
                  child: Image.asset(asset.asset, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
                ),
        ),
      ),
    );
  }

  Widget _pinWidget(AppStore store, Palette p, MapPin pin, Size img) {
    final e = pin.entryId == null ? null : store.entry(pin.entryId!);
    final target = pin.mapId == null ? null : store.map(pin.mapId);
    final alive = e != null && !e.deleted;
    final t = alive ? store.typeOf(e) : null;
    final color = t == null ? p.accent : Color(t.color);
    final label = alive ? e.title : (target?.name ?? pin.label);
    final at = _toLocal(pin, img);
    return Positioned(
      left: at.dx - 70,
      top: at.dy - _pin,
      width: 140,
      child: IgnorePointer(
        child: Column(
          children: [
            Container(
              width: _pin,
              height: _pin,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 1))],
              ),
              child: symbolById(pin.symbol) != null
                  ? Center(
                      child: SymbolImage(symbol: symbolById(pin.symbol)!, size: _pin - 12, color: const Color(0xFF141318)),
                    )
                  : alive
                  ? ClipOval(
                      child: EntryAvatar(entry: e, size: _pin - 4),
                    )
                  : Icon(target != null ? Icons.map_outlined : Icons.place, size: 18, color: Colors.black87),
            ),
            const SizedBox(height: 2),
            if (label.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: p.ground.withValues(alpha: .85), borderRadius: BorderRadius.circular(6)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink),
                      ),
                    ),
                    if (alive && target != null) ...[const SizedBox(width: 3), Icon(Icons.map_outlined, size: 12, color: p.muted)],
                  ],
                ),
              ),
          ],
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

/// Vorschau beim Antippen eines Pins: die Idee wie im Lexikon.
class _PinPreview extends StatelessWidget {
  const _PinPreview({required this.entry, required this.target});
  final Entry? entry;
  final WorldMap? target;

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
                  TextButton(onPressed: () => Navigator.pop(context, 'remove'), child: Text(tr('Pin entfernen'))),
                  TextButton(onPressed: () => Navigator.pop(context, 'symbol'), child: Text(tr('Symbol wählen …'))),
                  if (target != null)
                    OutlinedButton.icon(
                      onPressed: () => Navigator.pop(context, 'map'),
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: Text(tr('Zur Karte „{0}“', {'0': target!.name})),
                    ),
                  if (e != null && !e.deleted)
                    FilledButton(onPressed: () => Navigator.pop(context, 'open'), child: Text(tr('Idee öffnen'))),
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

/// Was der neue Pin zeigt: neuer Ort (String), bestehende Idee (Entry) oder Detailkarte (WorldMap).
class _PinPicker extends StatefulWidget {
  const _PinPicker({required this.map});
  final WorldMap map;

  @override
  State<_PinPicker> createState() => _PinPickerState();
}

class _PinPickerState extends State<_PinPicker> {
  String q = '';
  final name = TextEditingController();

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
            .where((e) => q.isEmpty || '${e.title} ${e.text} ${e.tags.join(' ')}'.toLowerCase().contains(q.toLowerCase()))
            .toList()
          // Orte zuerst.
          ..sort((a, b) => (a.typeId == 'ort' ? 0 : 1).compareTo(b.typeId == 'ort' ? 0 : 1));
    final others = store.maps.where((m) => m.id != widget.map.id).toList();
    void create() {
      if (name.text.trim().isNotEmpty) Navigator.pop(context, name.text.trim());
    }

    return AlertDialog(
      title: Text(tr('Pin setzen')),
      content: SizedBox(
        width: 440,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                tr('Oder eine bestehende Idee oder Karte wählen:'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted),
              ),
            ),
            TextField(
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

/// Woher das Bild einer neuen Karte kommt: eigenes Bild, leeres Pergament oder Beispielkarte.
class _MapSourcePicker extends StatelessWidget {
  const _MapSourcePicker();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget option(Object value, Widget leading, String title, String subtitle) => ListTile(
      leading: SizedBox(width: 56, height: 56, child: leading),
      title: Text(title),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: p.muted)),
      onTap: () => Navigator.pop(context, value),
    );
    Widget thumb(String asset) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.asset(asset, fit: BoxFit.cover, cacheWidth: 160),
    );
    return SimpleDialog(
      title: Text(tr('Kartenbild')),
      children: [
        option('file', Icon(Icons.image_outlined, size: 32, color: p.muted), tr('Eigenes Bild wählen …'), tr('Ein Bild von deinem Gerät')),
        for (final pa in parchments) option(pa, thumb(pa.asset), pa.name, tr('Leer, zum Bestempeln')),
        option('sample', thumb(parchments.first.asset), tr('Beispielkarte'), tr('Pergament mit Bergen, Wald, Burg und Küste')),
      ],
    );
  }
}

/// Kacheln für das Ausrichten der Stempel.
class _GridPainter extends CustomPainter {
  _GridPainter({required this.cell, required this.color});
  final double cell;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (cell < 4) return;
    final paint = Paint()
      ..color = color.withValues(alpha: .35)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= size.width + .5; x += cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height + .5; y += cell) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.cell != cell || old.color != color;
}

/// Auswahl der Kenney-Stempel im Stempel-Modus: nach Gruppen, mit Suchfeld oben rechts.
class _StampPanel extends StatelessWidget {
  const _StampPanel({required this.selected, required this.query, required this.onQuery, required this.onPick});
  final String? selected;
  final String query;
  final ValueChanged<String> onQuery, onPick;

  static String groupName(String g) => switch (g) {
    'bauten' => tr('Gebäude'),
    'natur' => tr('Natur'),
    _ => tr('Wege & Zeichen'),
  };

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final q = query.toLowerCase();
    bool hit(MapStampAsset s) => q.isEmpty || '${s.de} ${s.en}'.toLowerCase().contains(q);
    final groups = [
      for (final g in stampGroups)
        if (mapStamps.any((s) => s.group == g && hit(s))) (g, mapStamps.where((s) => s.group == g && hit(s)).toList()),
    ];
    Widget tile(MapStampAsset s) {
      final on = s.id == selected;
      return Tooltip(
        message: s.name,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onPick(s.id),
          child: Container(
            width: 52,
            height: 52,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              // Die Stempel sind dunkel gezeichnet: immer auf hellem Pergament-Ton zeigen.
              color: on ? const Color(0xFFF1E2C0) : const Color(0xFFF7EEDB),
              border: Border.all(color: on ? p.accent : p.line, width: on ? 2 : 1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Image.asset(s.asset, fit: BoxFit.contain),
          ),
        ),
      );
    }

    return Material(
      color: p.ground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 6),
            child: Row(
              children: [
                Text(
                  tr('Stempel'),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink),
                ),
                const Spacer(),
                SizedBox(
                  width: 140,
                  height: 36,
                  child: TextField(
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 18),
                      prefixIconConstraints: const BoxConstraints(minWidth: 30),
                      hintText: tr('Filtern …'),
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    onChanged: (v) => onQuery(v.trim()),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: groups.isEmpty
                ? Center(
                    child: Text(tr('Kein Stempel gefunden.'), style: TextStyle(color: p.muted)),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    children: [
                      for (final (g, list) in groups) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
                          child: Text(
                            groupName(g),
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted),
                          ),
                        ),
                        Wrap(spacing: 6, runSpacing: 6, children: [for (final s in list) tile(s)]),
                      ],
                    ],
                  ),
          ),
        ],
      ),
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
