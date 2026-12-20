import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'lexicon.dart';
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
    return store.map(_mapId) ?? maps.first;
  }

  void _loadSize(String path) {
    if (_sizes.containsKey(path)) return;
    _sizes[path] = Size.zero;
    final stream = FileImage(File(path)).resolve(ImageConfiguration.empty);
    late ImageStreamListener l;
    l = ImageStreamListener((info, _) {
      stream.removeListener(l);
      if (mounted) setState(() => _sizes[path] = Size(info.image.width.toDouble(), info.image.height.toDouble()));
    }, onError: (_, _) => stream.removeListener(l));
    stream.addListener(l);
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

  MapPin? _hit(WorldMap m, Size img, Offset local) {
    for (final x in m.pins.reversed) {
      final c = _toLocal(x, img) - const Offset(0, _pin / 2);
      if ((c - local).distance <= _pin / 2 + 6) return x;
    }
    return null;
  }

  void _show(String id, {bool remember = true}) {
    setState(() {
      if (remember && _mapId != null && _mapId != id) _trail.add(_mapId!);
      _mapId = id;
      _fitted = null;
      _placing = false;
    });
  }

  Future<void> _newMap(AppStore store) async {
    final name = await _askName(context, tr('Neue Karte'), '');
    if (name == null || !mounted) return;
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
    if (!mounted) return;
    final m = await store.createMap(name, picked.isEmpty ? null : picked.first);
    _show(m.id);
  }

  Future<void> _replaceImage(AppStore store, WorldMap m) async {
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Kartenbild wählen'), type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    final old = store.mapImagePath(m);
    await store.setMapImage(m, picked.first);
    if (old != null) {
      unawaited(FileImage(File(old)).evict());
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
    m.pins.add(pin);
    await store.saveMap(m);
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
    } else if (v == 'remove') {
      m.pins.remove(pin);
      await store.saveMap(m);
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
        PopupMenuItem(value: 'link', child: Text(tr('Detailkarte verknüpfen …'))),
        PopupMenuItem(value: 'remove', child: Text(tr('Pin entfernen'))),
      ],
    );
    if (!mounted || v == null) return;
    if (v == 'open' && e != null) {
      await openEntry(context, e);
    } else if (v == 'map' && target != null) {
      _show(target.id);
    } else if (v == 'link') {
      final others = store.maps.where((x) => x.id != m.id).toList();
      final picked = await showDialog<WorldMap>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(tr('Detailkarte verknüpfen …')),
          children: [
            if (others.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(tr('Keine weitere Karte in dieser Welt.'))),
            for (final o in others) SimpleDialogOption(onPressed: () => Navigator.pop(c, o), child: Text(o.name)),
          ],
        ),
      );
      if (picked != null) {
        pin.mapId = picked.id;
        await store.saveMap(m);
      }
    } else if (v == 'remove') {
      m.pins.remove(pin);
      await store.saveMap(m);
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
    _drag = ev.buttons == kSecondaryMouseButton || _placing ? null : _hit(m, img, ev.localPosition);
  }

  void _move(PointerMoveEvent ev, Size img) {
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
    if (_downAt != null && (ev.localPosition - _downAt!).distance > 6) _moved = true;
    if (!_moved) return;
    final delta = ev.localPosition - last;
    setState(() {
      if (_drag != null) {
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
    if (drag != null && _moved) {
      unawaited(store.saveMap(m));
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
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final map = _map(store);
    if (map != null) _mapId = map.id;
    final maps = store.maps;
    final path = map == null ? null : store.mapImagePath(map);
    if (path != null) _loadSize(path);
    final img = path == null ? Size.zero : (_sizes[path] ?? Size.zero);
    final back = _trail.isEmpty ? null : store.map(_trail.last);

    final header = Padding(
      padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (widget.onBack != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(tooltip: tr('Zurück (Esc)'), onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
            ),
          Expanded(
            child: Text(tr('Landkarten'), style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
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
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) async {
              if (v == 'new') {
                await _newMap(store);
              } else if (v == 'image' && map != null) {
                await _replaceImage(store, map);
              } else if (v == 'rename' && map != null) {
                final name = await _askName(context, tr('Umbenennen'), map.name);
                if (name != null && name.isNotEmpty) {
                  map.name = name;
                  await store.saveMap(map);
                }
              } else if (v == 'delete' && map != null) {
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
            ],
          ),
        ]),
        const SizedBox(height: 4),
        Text(tr('Pin antippen für Vorschau, ziehen zum Verschieben, Rechtsklick für Menü.'),
            style: TextStyle(fontSize: 13, color: p.muted)),
        if (map != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (back != null)
              OutlinedButton.icon(
                onPressed: () => _show(_trail.removeLast(), remember: false),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: Text(tr('Zurück zu „{0}“', {'0': back.name})),
              ),
            if (map.image != null)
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
            if (map.image != null)
              IconButton(
                tooltip: tr('Alles zeigen'),
                onPressed: () => setState(() => _fit(img)),
                icon: const Icon(Icons.fit_screen_outlined),
              ),
          ]),
        ],
      ]),
    );

    Widget body;
    if (map == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.map_outlined, size: 48, color: p.muted),
          const SizedBox(height: 12),
          Text(tr('Noch keine Karte in dieser Welt.'), style: TextStyle(color: p.muted)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _newMap(store), child: Text(tr('Karte anlegen'))),
        ]),
      );
    } else if (path == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.image_outlined, size: 48, color: p.muted),
          const SizedBox(height: 12),
          Text(tr('Diese Karte hat noch kein Bild.'), style: TextStyle(color: p.muted)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _replaceImage(store, map), child: Text(tr('Bild wählen'))),
        ]),
      );
    } else if (img.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = LayoutBuilder(builder: (context, c) {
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
              onPointerMove: (e) => _move(e, img),
              onPointerUp: (e) => _up(e, store, map, img),
              onPointerCancel: (e) => _up(e, store, map, img),
              onPointerSignal: _wheel,
              child: Stack(children: [
                Positioned(
                  left: pan.dx,
                  top: pan.dy,
                  width: img.width * zoom,
                  height: img.height * zoom,
                  child: IgnorePointer(
                    child: Image.file(File(path), fit: BoxFit.fill, filterQuality: FilterQuality.medium, gaplessPlayback: true),
                  ),
                ),
                for (final pin in map.pins) _pinWidget(store, p, pin, img),
              ]),
            ),
          ),
        );
      });
    }

    return Scaffold(
      backgroundColor: p.ground,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        Divider(height: 1, color: p.line),
        Expanded(child: body),
      ]),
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
        child: Column(children: [
          Container(
            width: _pin,
            height: _pin,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 1))],
            ),
            child: alive
                ? ClipOval(child: EntryAvatar(entry: e, size: _pin - 4))
                : Icon(target != null ? Icons.map_outlined : Icons.place, size: 18, color: Colors.black87),
          ),
          const SizedBox(height: 2),
          if (label.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: p.ground.withValues(alpha: .85), borderRadius: BorderRadius.circular(6)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink)),
                ),
                if (alive && target != null) ...[
                  const SizedBox(width: 3),
                  Icon(Icons.map_outlined, size: 12, color: p.muted),
                ],
              ]),
            ),
        ]),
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: e == null || e.deleted
                ? Center(child: Text(tr('Die Idee zu diesem Pin gibt es nicht mehr.')))
                : LexiconReader(entryId: e.id, onOpen: (x) => openEntry(context, x)),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
              TextButton(onPressed: () => Navigator.pop(context, 'remove'), child: Text(tr('Pin entfernen'))),
              if (target != null)
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, 'map'),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: Text(tr('Zur Karte „{0}“', {'0': target!.name})),
                ),
              if (e != null && !e.deleted)
                FilledButton(onPressed: () => Navigator.pop(context, 'open'), child: Text(tr('Idee öffnen'))),
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Schließen'))),
            ]),
          ),
        ]),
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
    final list = store.worldEntries()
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
            Row(children: [
              Expanded(
                child: TextField(
                  controller: name,
                  autofocus: true,
                  decoration: InputDecoration(hintText: tr('Name des neuen Orts'), prefixIcon: const Icon(Icons.add_location_alt_outlined)),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => create(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: name.text.trim().isEmpty ? null : create,
                child: Text(tr('Neuen Ort erstellen')),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(tr('Oder eine bestehende Idee oder Karte wählen:'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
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
