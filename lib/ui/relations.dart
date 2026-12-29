import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../storyboard_model.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'pan_zoom.dart';
import 'storyboard.dart' show SaveSwitch;
import 'theme.dart';
import 'view_memory.dart';
import 'worlds_ui.dart';

/// Beziehungsnetz: Ideen (meist Figuren) als Kreise, Linien aus ihren Beziehungen.
/// Die Positionen liegen in einem Board mit `kind: relations`, die Beziehungen in den Ideen selbst.
class RelationsPage extends StatefulWidget {
  const RelationsPage({super.key, this.onBack});

  /// Zurück zum Storyboard (Knopf links neben dem Titel).
  final VoidCallback? onBack;

  @override
  State<RelationsPage> createState() => _RelationsPageState();
}

const _node = 60.0;

class _RelationsPageState extends State<RelationsPage> with PanZoom {
  String? _netId;
  final Set<String> _hiddenKinds = {};

  // Schalter „Speichern“ wie im Storyboard: null = schaltet sich bei der ersten Änderung ein,
  // false = Änderungen am Netz (Positionen, wer drin ist) beim Verlassen verwerfen.
  bool? _saveMode;
  String? _shown;
  AppStore? _store;

  void _touch(AppStore store, Board b) {
    store.touchBoard(b, notify: true);
    _saveMode ??= true;
    if (mounted) setState(() {});
  }

  void _setSaveMode(AppStore store, Board b, bool on) {
    setState(() => _saveMode = on);
    store.holdBoard(b.id, !on);
  }

  void _leave(AppStore store, String id) {
    final discard = _saveMode == false;
    _saveMode = null;
    if (discard) {
      unawaited(store.discardBoard(id));
    } else {
      unawaited(store.commitBoards());
    }
  }

  @override
  void dispose() {
    final store = _store, id = _shown;
    if (store != null && id != null) _leave(store, id);
    super.dispose();
  }

  BoardCard? _drag;
  String? _fitted;

  Board? _net(AppStore store) {
    final nets = store.relationNets;
    if (nets.isEmpty) return null;
    return nets.where((b) => b.id == _netId).firstOrNull ?? nets.first;
  }

  /// Das ganze Netz zeigen.
  void _fit(Board b) {
    if (b.cards.isEmpty) {
      pan = const Offset(40, 40);
      zoom = 1;
      return;
    }
    var r = Rect.fromCircle(center: Offset(b.cards.first.x, b.cards.first.y), radius: 1);
    for (final c in b.cards.skip(1)) {
      r = r.expandToInclude(Rect.fromCircle(center: Offset(c.x, c.y), radius: 1));
    }
    // Platz für Kreis und Namen darunter.
    fitRect(Rect.fromLTRB(r.left - 80, r.top - 50, r.right + 80, r.bottom + 80), max: 1.2);
  }

  BoardCard? _hit(Board b, Offset world) {
    for (final c in b.cards.reversed) {
      if ((Offset(c.x, c.y) - world).distance <= _node / 2 + 4) return c;
    }
    return null;
  }

  Future<void> _ensureNet(AppStore store) async {
    final b = await store.createRelationNet(tr('Beziehungsnetz'));
    setState(() => _netId = b.id);
  }

  Offset _freeSpot(Board b) {
    // Neue Kreise im Kreis um die Mitte verteilen.
    final i = b.cards.length;
    final r = 140.0 + 40 * (i ~/ 8);
    final a = i * (2 * math.pi / 8) + (i ~/ 8) * .4;
    return Offset(420 + r * math.cos(a), 300 + r * math.sin(a));
  }

  Future<void> _add(AppStore store, Board b, List<Entry> list) async {
    for (final e in list) {
      if (b.cards.any((c) => c.entryId == e.id)) continue;
      final at = _freeSpot(b);
      b.cards.add(BoardCard(id: store.newId(), kind: CardKind.idea, entryId: e.id, x: at.dx, y: at.dy));
    }
    _touch(store, b);
  }

  Future<void> _addFigures(AppStore store, Board b) async {
    final figures = store.worldEntries().where((e) => e.typeId == 'figur').toList()
      ..sort((a, x) => a.title.toLowerCase().compareTo(x.title.toLowerCase()));
    await _add(store, b, figures);
  }

  Future<void> _pick(AppStore store, Board b) async {
    final choice = await showDialog<Object>(
      context: context,
      builder: (_) => _NetPicker(exclude: {for (final c in b.cards) ?c.entryId}),
    );
    if (!mounted || choice == null) return;
    if (choice is Entry) {
      await _add(store, b, [choice]);
    } else if (choice is String && choice.trim().isNotEmpty) {
      await _add(store, b, [await _createFigure(store, choice.trim())]);
    }
  }

  /// Neue Figur in der gewählten Welt: in die Kategorie, in der schon die meisten Figuren liegen.
  Future<Entry> _createFigure(AppStore store, String name) async {
    final counts = <String, int>{};
    for (final e in store.worldEntries().where((e) => e.typeId == 'figur')) {
      counts[e.categoryId] = (counts[e.categoryId] ?? 0) + 1;
    }
    final cats = store.categories;
    String catId;
    if (counts.isNotEmpty) {
      catId = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    } else if (cats.isNotEmpty) {
      catId = cats.first.id;
    } else {
      catId = (await store.addCategory(tr('Figuren'), categoryColors.first)).id;
    }
    final e = await store.createEntry(catId);
    e
      ..title = name
      ..typeId = 'figur';
    await store.saveEntry(e);
    return e;
  }

  Future<void> _nodeMenu(AppStore store, Board b, BoardCard c, Offset global) async {
    final e = store.entry(c.entryId ?? '');
    if (e == null) return;
    final rels = store.relationsOf(e);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(global.dx, global.dy, global.dx, global.dy),
      items: [
        PopupMenuItem(value: 'open', child: Text(tr('Idee öffnen'))),
        PopupMenuItem(value: 'rel', child: Text(tr('Beziehung zu …'))),
        for (final r in rels.where((r) => r.outgoing))
          PopupMenuItem(value: 'edit:${r.relation.id}', child: Text(tr('Bearbeiten: {0}', {'0': '${r.label} – ${r.other.title}'}))),
        PopupMenuItem(value: 'remove', child: Text(tr('Aus dem Netz nehmen'))),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'open') {
      await openEntry(context, e);
    } else if (choice == 'rel') {
      await showRelationDialog(context, e);
      if (mounted) {
        // Neue Gegenseite gleich mit ins Netz holen.
        final missing = store.relationsOf(e).map((r) => r.other).where((o) => !b.cards.any((x) => x.entryId == o.id)).toList();
        if (missing.isNotEmpty) await _add(store, b, missing);
      }
    } else if (choice.startsWith('edit:')) {
      final id = choice.substring(5);
      final r = e.relations.where((x) => x.id == id).firstOrNull;
      if (r != null) await showRelationDialog(context, e, existing: r);
    } else if (choice == 'remove') {
      b.cards.remove(c);
      _touch(store, b);
    }
  }

  void _down(PointerDownEvent ev, AppStore store, Board b) {
    if (pointerDown(ev)) {
      // Zwei Finger: Zoomen statt Ziehen.
      if (moved && _drag != null) _touch(store, b);
      _drag = null;
      return;
    }
    _drag = ev.buttons == kSecondaryMouseButton ? null : _hit(b, toWorld(ev.localPosition));
  }

  void _move(PointerMoveEvent ev) {
    final delta = pointerMove(ev);
    if (delta == null) return;
    setState(() {
      if (_drag != null) {
        _drag!
          ..x += delta.dx / zoom
          ..y += delta.dy / zoom;
      } else {
        pan += delta;
      }
    });
  }

  void _up(PointerEvent ev, AppStore store, Board b) {
    final tap = pointerUp(ev);
    final dragged = moved && _drag != null;
    _drag = null;
    if (dragged) {
      _touch(store, b);
    } else if (tap) {
      final c = _hit(b, toWorld(ev.localPosition));
      if (c != null) _nodeMenu(store, b, c, ev.position);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final net = _net(store);
    final nets = store.relationNets;
    _store = store;
    if (net?.id != _shown) {
      // Anderes Netz gezeigt: das vorige nach Schalterstellung speichern oder verwerfen.
      final prev = _shown;
      _shown = net?.id;
      if (prev != null && store.board(prev) != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _leave(store, prev));
      }
    }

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
            child: Text(tr('Beziehungsnetz'), style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
          ),
          if (nets.length > 1)
            DropdownButton<String>(
              value: net?.id,
              underline: const SizedBox.shrink(),
              items: [for (final b in nets) DropdownMenuItem(value: b.id, child: Text(b.name))],
              onChanged: (v) => setState(() => _netId = v),
            ),
          if (net != null)
            SaveSwitch(
              on: _saveMode ?? false,
              dirty: store.isBoardDirty(net.id),
              compact: narrow,
              onChanged: (v) => _setSaveMode(store, net, v),
            ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (v) async {
              if (v == 'new') {
                final name = await _askName(context, tr('Neues Netz'), '');
                if (name != null) {
                  final b = await store.createRelationNet(name);
                  setState(() => _netId = b.id);
                }
              } else if (v == 'rename' && net != null) {
                final name = await _askName(context, tr('Umbenennen'), net.name);
                if (name != null) {
                  net.name = name;
                  await store.saveBoardProps(net, {'name'});
                }
              } else if (v == 'delete' && net != null) {
                await store.deleteBoard(net);
                setState(() => _netId = null);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'new', child: Text(tr('Neues Netz'))),
              if (net != null) PopupMenuItem(value: 'rename', child: Text(tr('Umbenennen'))),
              if (net != null) PopupMenuItem(value: 'delete', child: Text(tr('Netz löschen'))),
            ],
          ),
        ]),
        const SizedBox(height: 4),
        Text(tr('Beziehungen gehören zur Idee und erscheinen in jedem Netz. Antippen für Menü, ziehen zum Verschieben.'),
            style: TextStyle(fontSize: 13, color: p.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (net != null) ...[
            FilledButton.tonalIcon(
              onPressed: () => _addFigures(store, net),
              icon: const Icon(Icons.person_add_alt, size: 18),
              label: Text(tr('Alle Figuren holen')),
            ),
            OutlinedButton.icon(
              onPressed: () => _pick(store, net),
              icon: const Icon(Icons.add, size: 18),
              label: Text(tr('Idee hinzufügen')),
            ),
            ZoomButtons(onZoom: zoomBy, onFit: () => setState(() => _fit(net)), label: ZoomButtons.percent(context, zoom)),
            const SizedBox(width: 6),
          ],
          for (final k in relationKinds)
            FilterChip(
              label: Text(relationKindLabel(k)),
              avatar: CircleAvatar(backgroundColor: Color(relationKindColor(k)), radius: 5),
              selected: !_hiddenKinds.contains(k),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => v ? _hiddenKinds.remove(k) : _hiddenKinds.add(k)),
            ),
        ]),
      ]),
    );

    Widget body;
    if (net == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.hub_outlined, size: 48, color: p.muted),
          const SizedBox(height: 12),
          Text(tr('Noch kein Beziehungsnetz in dieser Welt.'), style: TextStyle(color: p.muted)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _ensureNet(store), child: Text(tr('Netz anlegen'))),
        ]),
      );
    } else {
      final ids = {for (final c in net.cards) ?c.entryId};
      final rels = store.relationsAmong(ids).where((r) => !_hiddenKinds.contains(r.relation.kind)).toList();
      final pos = {for (final c in net.cards) ?c.entryId: Offset(c.x, c.y)};
      body = LayoutBuilder(builder: (context, box) {
        view = box.biggest;
        final seen = ViewMemory.of(store).canvas;
        if (_fitted != net.id) {
          _fitted = net.id;
          // Beim ersten Mal das ganze Netz zeigen, danach den Ausschnitt vom letzten Mal.
          if (seen[net.id] case final v?) {
            pan = v.pan;
            zoom = v.zoom;
          } else {
            _fit(net);
          }
        }
        seen[net.id] = (pan: pan, zoom: zoom);
        return ClipRect(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _down(e, store, net),
          onPointerMove: _move,
          onPointerUp: (e) => _up(e, store, net),
          onPointerCancel: (e) => _up(e, store, net),
          onPointerSignal: pointerSignal,
          onPointerPanZoomStart: padStart,
          onPointerPanZoomUpdate: padUpdate,
          child: Stack(children: [
            Positioned.fill(
              child: CustomPaint(painter: _LinesPainter(rels, pos, pan, zoom, p, Theme.of(context).textTheme.bodySmall!)),
            ),
            for (final c in net.cards)
              if (store.entry(c.entryId ?? '') case final e? when !e.deleted)
                Positioned(
                  left: pan.dx + (c.x - 60) * zoom,
                  top: pan.dy + (c.y - _node / 2) * zoom,
                  width: 120 * zoom,
                  child: IgnorePointer(
                    child: Column(children: [
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: store.typeOf(e) == null ? p.line : Color(store.typeOf(e)!.color),
                        ),
                        child: ClipOval(child: EntryAvatar(entry: e, size: (_node - 4) * zoom)),
                      ),
                      SizedBox(height: 4 * zoom),
                      Text(e.title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12 * zoom, fontWeight: FontWeight.w600, color: p.ink)),
                    ]),
                  ),
                ),
            if (net.cards.isEmpty)
              Center(child: Text(tr('Hole Figuren oder Ideen ins Netz.'), style: TextStyle(color: p.muted))),
          ]),
        ),
        );
      });
    }

    return Focus(
      autofocus: true,
      onKeyEvent: (_, ev) {
        if (net == null) return KeyEventResult.ignored;
        if (ev is KeyDownEvent && ev.logicalKey == LogicalKeyboardKey.keyS && HardwareKeyboard.instance.isControlPressed) {
          _setSaveMode(store, net, true);
          unawaited(store.commitBoards());
          return KeyEventResult.handled;
        }
        return panZoomKey(ev, () => _fit(net));
      },
      child: Scaffold(
      backgroundColor: p.ground,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        Divider(height: 1, color: p.line),
        Expanded(child: body),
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

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.rels, this.pos, this.pan, this.zoom, this.p, this.textStyle);
  final List<RelationView> rels;
  final Map<String, Offset> pos;
  final Offset pan;
  final double zoom;
  final Palette p;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    // Mehrere Beziehungen zwischen denselben zwei Ideen leicht versetzt zeichnen.
    final pairCount = <String, int>{};
    for (final r in rels) {
      final a = pos[r.owner.id], b = pos[r.other.id];
      if (a == null || b == null) continue;
      final key = ([r.owner.id, r.other.id]..sort()).join('|');
      final n = pairCount[key] = (pairCount[key] ?? 0) + 1;
      final pa = pan + a * zoom, pb = pan + b * zoom;
      final dir = pb - pa;
      if (dir.distance < 1) continue;
      final normal = Offset(-dir.dy, dir.dx) / dir.distance;
      final shift = normal * ((n - 1) * 14.0 * zoom);
      final color = Color(relationKindColor(r.relation.kind));
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2.2 * zoom
        ..style = PaintingStyle.stroke;
      final ctrl = (pa + pb) / 2 + shift * 2;
      final path = Path()
        ..moveTo(pa.dx, pa.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, pb.dx, pb.dy);
      canvas.drawPath(path, paint);
      // Beschriftungen: Jedes Schild nennt die Rolle der Idee, auf die sein Pfeil zeigt
      // („label“ = was der Besitzer ist, „back“ = was die andere Idee ist).
      Offset at(double t) => pa * ((1 - t) * (1 - t)) + ctrl * (2 * (1 - t) * t) + pb * (t * t);
      Offset dirAt(double t) {
        final d = (ctrl - pa) * (2 * (1 - t)) + (pb - ctrl) * (2 * t);
        return d.distance < .001 ? Offset.zero : d / d.distance;
      }

      final lb = r.relation.label.trim(), bk = r.relation.back.trim();
      if (lb.isNotEmpty && bk.isNotEmpty && lb != bk) {
        _tag(canvas, lb, at(.3), -dirAt(.3), color);
        _tag(canvas, bk, at(.7), dirAt(.7), color);
      } else if (lb.isNotEmpty || bk.isNotEmpty) {
        _tag(canvas, lb.isNotEmpty ? lb : bk, at(.5), lb.isNotEmpty ? -dirAt(.5) : dirAt(.5), color);
      } else {
        _tag(canvas, relationKindLabel(r.relation.kind), at(.5), null, color);
      }
    }
  }

  /// Schild mit Text an [center]; mit [dir] zeigt ein Pfeil dahinter in diese Richtung.
  void _tag(Canvas canvas, String text, Offset center, Offset? dir, Color color) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: textStyle.copyWith(fontSize: 11 * zoom, color: p.ink)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 140 * zoom);
    final box = Rect.fromCenter(center: center, width: tp.width + 12 * zoom, height: tp.height + 6 * zoom);
    if (dir != null && dir != Offset.zero) {
      // Pfeilspitze knapp außerhalb des Schilds, auf der Linie.
      final reach = (dir.dx.abs() * box.width / 2 + dir.dy.abs() * box.height / 2) + 9 * zoom;
      final tip = center + dir * reach;
      final n = Offset(-dir.dy, dir.dx);
      final base = tip - dir * (8 * zoom);
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(base.dx + n.dx * 4.5 * zoom, base.dy + n.dy * 4.5 * zoom)
          ..lineTo(base.dx - n.dx * 4.5 * zoom, base.dy - n.dy * 4.5 * zoom)
          ..close(),
        Paint()..color = color,
      );
    }
    final rr = RRect.fromRectAndRadius(box, const Radius.circular(99));
    canvas.drawRRect(rr, Paint()..color = p.card);
    canvas.drawRRect(
        rr,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
    tp.paint(canvas, box.topLeft + Offset(6 * zoom, 3 * zoom));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

/// Wie „Idee aufs Board legen“ im Storyboard: neue Figur anlegen oder vorhandene Idee holen.
/// Gibt eine [Entry] zurück oder den Namen der neuen Figur.
class _NetPicker extends StatefulWidget {
  const _NetPicker({required this.exclude});
  final Set<String> exclude;

  @override
  State<_NetPicker> createState() => _NetPickerState();
}

class _NetPickerState extends State<_NetPicker> {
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
    final list = store.worldEntries()
        .where((e) => !widget.exclude.contains(e.id) && !e.isEmpty)
        .where((e) => q.isEmpty || '${e.title} ${e.text} ${e.tags.join(' ')}'.toLowerCase().contains(q.toLowerCase()))
        .toList()
      // Figuren zuerst.
      ..sort((a, b) => (a.typeId == 'figur' ? 0 : 1).compareTo(b.typeId == 'figur' ? 0 : 1));
    void create() {
      if (name.text.trim().isNotEmpty) Navigator.pop(context, name.text.trim());
    }

    return AlertDialog(
      title: Text(tr('Idee ins Netz holen')),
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
                  decoration: InputDecoration(hintText: tr('Name der neuen Figur'), prefixIcon: const Icon(Icons.person_add_alt)),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => create(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: name.text.trim().isEmpty ? null : create,
                child: Text(tr('Neue Figur erstellen')),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(tr('Oder eine bestehende Idee ins Netz holen:'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
            ),
            TextField(
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Ideen durchsuchen …')),
              onChanged: (v) => setState(() => q = v.trim()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: list.isEmpty
                  ? Center(child: Text(tr('Keine passende Idee, die noch nicht im Netz ist.'), style: TextStyle(color: p.muted)))
                  : ListView(
                      children: [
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
