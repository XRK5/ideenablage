import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import '../search.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'nav.dart';
import 'shell.dart' show SettingsGear;
import 'theme.dart';
import 'view_memory.dart';
import 'worlds_ui.dart';

/// Lexikon: alle Ideen mit Typ der gewählten Welt, nach Typ gruppiert, mit Lese-Ansicht.
class LexiconPage extends StatefulWidget {
  const LexiconPage({super.key});

  @override
  State<LexiconPage> createState() => _LexiconPageState();
}

class _LexiconPageState extends State<LexiconPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  ViewMemory? _memory;
  String? get _selected => _memory?.lexiconEntry;

  /// Vorher gelesene Einträge (breites Fenster), für „Zurück“.
  final List<String> _read = [];

  @override
  void initState() {
    super.initState();
    pageBack = _onBack;
    pageFind = _onFind;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_memory != null) return;
    _memory = ViewMemory.of(AppScope.of(context));
    _search.text = _memory!.lexiconQuery;
  }

  @override
  void dispose() {
    if (pageBack == _onBack) pageBack = null;
    if (pageFind == _onFind) pageFind = null;
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onFind() {
    _searchFocus.requestFocus();
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
  }

  /// Zurück: zum vorher gelesenen Eintrag, dann die Suche leeren.
  bool _onBack() {
    final store = AppScope.of(context);
    while (_read.isNotEmpty) {
      final id = _read.removeLast();
      final e = store.entry(id);
      if (e == null || e.deleted) continue;
      setState(() => _memory!.lexiconEntry = id);
      return true;
    }
    if (_search.text.isEmpty) return false;
    _setQuery('');
    return true;
  }

  void _setQuery(String v) {
    if (_search.text != v) _search.text = v;
    setState(() => _memory!.lexiconQuery = v);
  }

  List<Entry> _items(AppStore store) =>
      store.worldEntries().where((e) => store.typeOf(e) != null).where((e) => matchesQuery(store.searchText(e), _search.text)).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  void _open(BuildContext context, Entry e, bool narrow) {
    if (narrow) {
      final store = AppScope.of(context);
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => IdeaTrail(
            first: e.id,
            from: tr('Lexikon'),
            builder: (c, id, trail) => Scaffold(
              backgroundColor: Palette.of(c).ground,
              appBar: AppBar(
                title: Text(trail.backLabel(store), style: const TextStyle(fontSize: 15)),
                actions: [
                  if (trail.canForward)
                    IconButton(tooltip: tr('Vorwärts (Alt+→)'), onPressed: trail.forward, icon: const Icon(Icons.arrow_forward)),
                  if (trail.deep) IconButton(tooltip: tr('Schließen'), onPressed: trail.close, icon: const Icon(Icons.close)),
                ],
              ),
              body: LexiconReader(entryId: id, onOpen: (x) => trail.open(x.id)),
            ),
          ),
        ),
      );
    } else if (e.id != _selected) {
      setState(() {
        if (_selected != null) _read.add(_selected!);
        _memory!.lexiconEntry = e.id;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 760;
    final items = _items(store);
    final byType = <EntryType, List<Entry>>{};
    for (final t in store.types) {
      final list = items.where((e) => e.typeId == t.id).toList();
      if (list.isNotEmpty) byType[t] = list;
    }
    final selected = _selected == null ? null : store.entry(_selected!);

    final list = ListView(
      padding: EdgeInsets.fromLTRB(narrow ? 12 : 24, narrow ? 16 : 28, narrow ? 12 : 16, 48),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('Lexikon'),
                style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink),
              ),
            ),
            const SettingsGear(),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          store.hasSeveralWorlds
              ? tr('{0} Einträge in {world}', {'0': items.length, 'world': store.currentWorld.name})
              : tr('{0} Einträge', {'0': items.length}),
          style: TextStyle(fontSize: 14, color: p.muted),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _search,
          focusNode: _searchFocus,
          onChanged: _setQuery,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(tooltip: tr('Suche leeren'), onPressed: () => _setQuery(''), icon: const Icon(Icons.close, size: 18)),
            hintText: tr('Im Lexikon suchen'),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 12),
        if (byType.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text(
              _search.text.trim().isNotEmpty
                  ? tr('Keine Einträge gefunden.')
                  : tr('Noch keine Einträge. Gib einer Idee einen Typ (z. B. Figur oder Ort), dann erscheint sie hier.'),
              style: TextStyle(color: p.muted),
            ),
          ),
        for (final t in byType.keys) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Row(
              children: [
                Icon(typeIcon(t), size: 16, color: typeColor(context, t)),
                const SizedBox(width: 6),
                Text(
                  t.name,
                  style: TextStyle(fontWeight: FontWeight.w700, color: typeColor(context, t)),
                ),
                const SizedBox(width: 6),
                Text('${byType[t]!.length}', style: TextStyle(color: p.muted, fontSize: 12)),
              ],
            ),
          ),
          for (final e in byType[t]!) _LexiconRow(entry: e, selected: !narrow && e.id == _selected, onTap: () => _open(context, e, narrow)),
        ],
      ],
    );

    if (narrow) return Scaffold(backgroundColor: p.ground, body: list);
    return Scaffold(
      backgroundColor: p.ground,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 340, child: list),
          VerticalDivider(width: 1, color: p.line),
          Expanded(
            child: selected == null || selected.deleted
                ? Center(
                    child: Text(tr('Eintrag links auswählen'), style: TextStyle(color: p.muted)),
                  )
                : LexiconReader(
                    key: ValueKey(selected.id),
                    entryId: selected.id,
                    onOpen: (x) => _open(context, x, false),
                    back: switch (_read.isEmpty ? null : store.entry(_read.last)) {
                      final e? when !e.deleted => (label: tr('Zurück: {0}', {'0': e.title.isEmpty ? tr('Ohne Titel') : e.title}), onTap: _onBack),
                      _ => null,
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _LexiconRow extends StatelessWidget {
  const _LexiconRow({required this.entry, required this.selected, required this.onTap});
  final Entry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final store = AppScope.of(context);
    final t = store.typeOf(entry);
    final sub = [
      if (t != null)
        for (final f in t.fields.where((f) => f.kind == FieldKind.text || f.kind == FieldKind.choice).take(2))
          if (entry.fieldText(f.id).isNotEmpty) entry.fieldText(f.id),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? p.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                EntryAvatar(entry: entry, size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title.isEmpty ? tr('Ohne Titel') : entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, color: p.ink),
                      ),
                      if (sub.isNotEmpty)
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.muted),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lese-Ansicht einer Idee: Bild, Steckbrief, Text mit erkannten Namen, Beziehungen, Teile.
class LexiconReader extends StatelessWidget {
  const LexiconReader({super.key, required this.entryId, required this.onOpen, this.back});
  final String entryId;
  final void Function(Entry e) onOpen;

  /// Zurück zum vorher gelesenen Eintrag (Lexikon im breiten Fenster).
  final ({String label, VoidCallback onTap})? back;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final e = store.entry(entryId);
    if (e == null || e.deleted) return const SizedBox.shrink();
    final t = store.typeOf(e);
    final img = portraitOf(store, e);
    final cat = store.category(e.categoryId);
    final parent = e.parentId == null ? null : store.entry(e.parentId!);
    final parts = store.partsOf(e);
    final rels = store.relationsOf(e);
    final narrow = MediaQuery.sizeOf(context).width < 760;

    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Text(
        s.toUpperCase(),
        style: TextStyle(fontSize: 11, letterSpacing: .8, fontWeight: FontWeight.w700, color: p.muted),
      ),
    );

    final facts = steckbriefFacts(context, e, onOpen);

    return ListView(
      padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, narrow || back != null ? 16 : 28, narrow ? 16 : 32, 48),
      children: [
        if (back != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: p.muted, padding: const EdgeInsets.only(right: 12)),
              onPressed: back!.onTap,
              icon: const Icon(Icons.arrow_back, size: 18),
              label: Text(back!.label, overflow: TextOverflow.ellipsis),
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (img != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(t?.id == 'figur' ? 60 : 14),
                child: Image.file(
                  File(store.filePath(e, img)),
                  width: 120,
                  height: 120,
                  fit: BoxFit.cover,
                  cacheWidth: 360,
                  errorBuilder: (_, _, _) => EntryAvatar(entry: e, size: 120),
                ),
              )
            else
              EntryAvatar(entry: e, size: 96),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title.isEmpty ? tr('Ohne Titel') : e.title,
                    style: TextStyle(fontSize: narrow ? 22 : 28, fontWeight: FontWeight.w700, color: p.ink),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (t != null) TypeChip(type: t),
                      if (cat != null) CategoryChip(name: cat.name, color: p.category(cat.color)),
                    ],
                  ),
                  if (parent != null && !parent.deleted) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        Text(tr('Teil von'), style: TextStyle(color: p.muted, fontSize: 13)),
                        _RefChip(entry: parent, onTap: () => onOpen(parent)),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => openEntry(context, e),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tr('Bearbeiten')),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (facts.isNotEmpty) ...[label(tr('Steckbrief')), ...facts],
        if (e.text.trim().isNotEmpty) ...[label(tr('Text')), LinkedText(entry: e, onName: onOpen)],
        if (rels.isNotEmpty) ...[
          label(tr('Beziehungen')),
          for (final r in rels)
            EntryRow(
              entry: r.other,
              subtitle: r.label,
              onTap: () => onOpen(r.other),
              trailing: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: Color(relationKindColor(r.relation.kind)), shape: BoxShape.circle),
              ),
            ),
        ],
        if (parts.isNotEmpty) ...[label(tr('Teile')), for (final x in parts) EntryRow(entry: x, onTap: () => onOpen(x))],
      ],
    );
  }
}

class _RefChip extends StatelessWidget {
  const _RefChip({required this.entry, required this.onTap});
  final Entry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(3, 3, 10, 3),
        decoration: BoxDecoration(
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            EntryAvatar(entry: entry, size: 20),
            const SizedBox(width: 6),
            Text(entry.title, style: TextStyle(fontSize: 13, color: p.accentText)),
          ],
        ),
      ),
    );
  }
}

/// Ausgefüllte Steckbrief-Felder einer Idee als Zeilen „Feld – Wert“ (nur Anzeige).
List<Widget> steckbriefFacts(BuildContext context, Entry e, void Function(Entry e) onOpen) {
  final store = AppScope.of(context);
  final p = Palette.of(context);
  final t = store.typeOf(e);
  final facts = <Widget>[];
  if (t != null) {
    for (final f in t.fields) {
      if (f.kind == FieldKind.image) continue;
      Widget? value;
      if (f.kind == FieldKind.ref) {
        final refs = [for (final id in e.fieldRefs(f.id)) ?store.entry(id)].where((x) => !x.deleted).toList();
        if (refs.isNotEmpty) {
          value = Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [for (final r in refs) _RefChip(entry: r, onTap: () => onOpen(r))],
          );
        }
      } else if (e.fieldText(f.id).isNotEmpty) {
        final v = f.kind == FieldKind.worldDate ? worldDateText(e.fieldText(f.id), store.world(store.worldOfEntry(e))) : e.fieldText(f.id);
        value = Text(v, style: TextStyle(color: p.ink, height: 1.4));
      }
      if (value == null) continue;
      facts.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 120,
                child: Text(f.name, style: TextStyle(color: p.muted, fontSize: 13)),
              ),
              Expanded(child: value),
            ],
          ),
        ),
      );
    }
  }

  return facts;
}
