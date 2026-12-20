import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../map_assets.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'entry_page.dart';
import 'symbols_ui.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Karte mit Überschrift im Stil der übrigen Seitenkarten der Idee.
class SideCard extends StatelessWidget {
  const SideCard({super.key, required this.title, required this.children, this.action});
  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink))),
              ?action,
            ]),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Steckbrief: die Felder des Typs der Idee zum Ausfüllen.
class SteckbriefCard extends StatelessWidget {
  const SteckbriefCard({super.key, required this.entry, required this.type});
  final Entry entry;
  final EntryType type;

  @override
  Widget build(BuildContext context) {
    return SideCard(
      title: tr('Steckbrief'),
      action: TypeChip(type: type),
      children: [
        SteckbriefFields(entry: entry, type: type),
      ],
    );
  }
}

/// Die Eingabefelder des Steckbriefs (ohne Karte, z. B. für das Storyboard-Panel).
class SteckbriefFields extends StatelessWidget {
  const SteckbriefFields({super.key, required this.entry, required this.type});
  final Entry entry;
  final EntryType type;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SymbolRow(entry: entry, type: type),
        const SizedBox(height: 10),
        if (type.fields.isEmpty)
          Text(tr('Dieser Typ hat noch keine Felder. Felder legst du in den Einstellungen unter „Ideen-Typen“ an.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
        for (final f in type.fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _FieldEditor(key: ValueKey('${entry.id}/${f.id}'), entry: entry, field: f),
          ),
      ],
    );
  }
}

/// Symbol der Idee (ab 1.23.0): erscheint ohne Bild statt der Anfangsbuchstaben, z. B. auf Pinnwand und Karte.
class _SymbolRow extends StatelessWidget {
  const _SymbolRow({required this.entry, required this.type});
  final Entry entry;
  final EntryType type;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final sym = symbolById(entry.symbol);
    Future<void> pick() async {
      final v = await showSymbolPicker(context, current: entry.symbol);
      if (v == null) return;
      entry.symbol = v;
      await store.saveEntry(entry);
    }

    return Row(children: [
      if (sym != null)
        Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Color(type.color), borderRadius: BorderRadius.circular(10)),
          child: SymbolImage(symbol: sym, size: 30, color: const Color(0xFF141318)),
        )
      else
        Icon(Icons.interests_outlined, color: p.muted),
      const SizedBox(width: 10),
      Expanded(
        child: Text(sym?.name ?? tr('Symbol'),
            overflow: TextOverflow.ellipsis, style: sym == null ? TextStyle(fontSize: 12, color: p.muted) : null),
      ),
      TextButton(onPressed: pick, child: Text(sym == null ? tr('Wählen') : tr('Ändern'))),
      if (sym != null)
        IconButton(
          tooltip: tr('Entfernen'),
          onPressed: () async {
            entry.symbol = null;
            await store.saveEntry(entry);
          },
          icon: const Icon(Icons.close, size: 18),
        ),
    ]);
  }
}

class _FieldEditor extends StatefulWidget {
  const _FieldEditor({super.key, required this.entry, required this.field});
  final Entry entry;
  final TypeField field;

  @override
  State<_FieldEditor> createState() => _FieldEditorState();
}

class _FieldEditorState extends State<_FieldEditor> {
  TextEditingController? _c;
  Timer? _debounce;
  late AppStore store;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
    final k = widget.field.kind;
    if (_c == null && (k == FieldKind.text || k == FieldKind.longText || k == FieldKind.number)) {
      _c = TextEditingController(text: widget.entry.fieldText(widget.field.id));
    }
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _saveText();
    }
    _c?.dispose();
    super.dispose();
  }

  void _saveText() {
    final v = _c!.text.trim();
    if (v == widget.entry.fieldText(widget.field.id)) return;
    widget.entry.setField(widget.field.id, v);
    store.saveEntry(widget.entry);
  }

  Future<void> _set(Object? v) async {
    widget.entry.setField(widget.field.id, v);
    await store.saveEntry(widget.entry);
  }

  Future<void> _addRef() async {
    final f = widget.field;
    final e = widget.entry;
    final world = store.worldEntries(store.worldOfEntry(e));
    final ofType = f.refType == null ? world : world.where((x) => x.typeId == f.refType).toList();
    final picked = await showDialog<Entry>(
      context: context,
      builder: (_) => EntryPicker(
        title: f.name,
        exclude: {e.id, ...e.fieldRefs(f.id)},
        only: ofType.isEmpty ? world : ofType,
      ),
    );
    if (picked != null) await _set([...e.fieldRefs(f.id), picked.id]);
  }

  Future<void> _pickImage() async {
    final e = widget.entry;
    final images = e.files.where(isImageFile).toList();
    String? choice;
    if (images.isNotEmpty) {
      choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            for (final name in images)
              ListTile(leading: const Icon(Icons.image_outlined), title: Text(name), onTap: () => Navigator.pop(c, name)),
            ListTile(leading: const Icon(Icons.upload_file), title: Text(tr('Neues Bild hinzufügen')), onTap: () => Navigator.pop(c, '+')),
          ]),
        ),
      );
      if (choice == null) return;
    }
    if (choice == null || choice == '+') {
      final picked = await FilePicker.pickFiles(dialogTitle: tr('Bild wählen'), type: FileType.image);
      if (picked.isEmpty) return;
      final before = e.files.toSet();
      await store.addFiles(e, picked);
      choice = e.files.where((f) => !before.contains(f)).firstOrNull;
      if (choice == null) return;
    }
    await _set(choice);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final f = widget.field;
    final e = widget.entry;
    final labelStyle = TextStyle(fontSize: 12, color: p.muted);
    Widget label() => Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(f.name, style: labelStyle));

    switch (f.kind) {
      case FieldKind.worldDate:
        return _WorldDateEditor(key: ValueKey('wd/${e.id}/${f.id}'), entry: e, field: f);
      case FieldKind.text:
      case FieldKind.longText:
      case FieldKind.number:
        return TextField(
          controller: _c,
          maxLines: f.kind == FieldKind.longText ? null : 1,
          minLines: 1,
          keyboardType: f.kind == FieldKind.number
              ? const TextInputType.numberWithOptions(decimal: true, signed: true)
              : (f.kind == FieldKind.longText ? TextInputType.multiline : TextInputType.text),
          onChanged: (_) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 600), _saveText);
          },
          decoration: InputDecoration(labelText: f.name, isDense: true),
        );
      case FieldKind.choice:
        final cur = e.fieldText(f.id);
        final options = [...f.options, if (cur.isNotEmpty && !f.options.contains(cur)) cur];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label(),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final o in options)
              ChoiceChip(
                label: Text(o),
                selected: o == cur,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => _set(v ? o : null),
              ),
          ]),
        ]);
      case FieldKind.ref:
        final refs = [for (final id in e.fieldRefs(f.id)) ?store.entry(id)].where((x) => !x.deleted).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          label(),
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final r in refs)
              InputChip(
                avatar: EntryAvatar(entry: r, size: 22),
                label: Text(r.title),
                visualDensity: VisualDensity.compact,
                onPressed: () => openEntry(context, r),
                onDeleted: () => _set(e.fieldRefs(f.id).where((x) => x != r.id).toList()),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 16),
              label: Text(refs.isEmpty ? tr('Wählen') : tr('Mehr')),
              visualDensity: VisualDensity.compact,
              onPressed: _addRef,
            ),
          ]),
        ]);
      case FieldKind.image:
        final name = e.fieldText(f.id);
        final has = name.isNotEmpty && e.files.contains(name);
        return Row(children: [
          if (has) EntryAvatar(entry: e, size: 44) else Icon(Icons.image_outlined, color: p.muted),
          const SizedBox(width: 10),
          Expanded(child: Text(has ? name : f.name, overflow: TextOverflow.ellipsis, style: has ? null : labelStyle)),
          TextButton(onPressed: _pickImage, child: Text(has ? tr('Ändern') : tr('Wählen'))),
          if (has) IconButton(tooltip: tr('Entfernen'), onPressed: () => _set(null), icon: const Icon(Icons.close, size: 18)),
        ]);
    }
  }
}

/// Beziehungen der Idee (auch die, die in der anderen Idee gespeichert sind).
class RelationsCard extends StatelessWidget {
  const RelationsCard({super.key, required this.entry});
  final Entry entry;

  @override
  Widget build(BuildContext context) => SideCard(title: tr('Beziehungen'), children: [RelationsList(entry: entry)]);
}

/// Liste der Beziehungen mit Knopf zum Hinzufügen.
class RelationsList extends StatelessWidget {
  const RelationsList({super.key, required this.entry});
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final rels = store.relationsOf(entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rels.isEmpty)
          Text(tr('Noch keine. Beziehungen erscheinen auch im Beziehungsnetz.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
        for (final r in rels)
          EntryRow(
            entry: r.other,
            subtitle: r.label,
            onTap: () => openEntry(context, r.other),
            trailing: IconButton(
              tooltip: tr('Bearbeiten'),
              icon: Icon(Icons.circle, size: 12, color: Color(relationKindColor(r.relation.kind))),
              onPressed: () => showRelationDialog(context, r.owner, existing: r.relation),
            ),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => showRelationDialog(context, entry),
          icon: const Icon(Icons.add, size: 18),
          label: Text(tr('Beziehung hinzufügen')),
        ),
      ],
    );
  }
}

/// „Teil von“ und die Teile dieser Idee (z. B. Regelwerk mit Unterpunkten, Ort in Region).
class PartsCard extends StatelessWidget {
  const PartsCard({super.key, required this.entry});
  final Entry entry;

  Future<void> _pickParent(BuildContext context) async {
    final store = AppScope.of(context);
    final picked = await showDialog<Entry>(
      context: context,
      builder: (_) => EntryPicker(
        title: tr('Teil von …'),
        exclude: {entry.id},
        only: store.worldEntries(store.worldOfEntry(entry)).where((x) => !store.wouldLoop(entry, x.id)).toList(),
      ),
    );
    if (picked == null) return;
    entry.parentId = picked.id;
    await store.saveEntry(entry);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final parent = entry.parentId == null ? null : store.entry(entry.parentId!);
    final parts = store.partsOf(entry);
    return SideCard(
      title: tr('Teil von'),
      children: [
        if (parent != null && !parent.deleted)
          EntryRow(
            entry: parent,
            onTap: () => openEntry(context, parent),
            trailing: IconButton(
              tooltip: tr('Entfernen'),
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                entry.parentId = null;
                store.saveEntry(entry);
              },
            ),
          )
        else
          OutlinedButton.icon(
            onPressed: () => _pickParent(context),
            icon: const Icon(Icons.account_tree_outlined, size: 18),
            label: Text(tr('Übergeordnete Idee wählen')),
          ),
        if (parts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(tr('Teile'), style: TextStyle(fontSize: 12, color: p.muted)),
          const SizedBox(height: 6),
          for (final x in parts) EntryRow(entry: x, onTap: () => openEntry(context, x)),
        ],
      ],
    );
  }
}

/// Gliederung aus den Überschriften (# …) im Text; ein Tipp springt an die Stelle.
class OutlineCard extends StatelessWidget {
  const OutlineCard({super.key, required this.items, required this.onJump});
  final List<OutlineItem> items;
  final void Function(OutlineItem item) onJump;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SideCard(
      title: tr('Gliederung'),
      children: [
        for (final it in items)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onJump(it),
            child: Padding(
              padding: EdgeInsets.fromLTRB(12.0 * (it.level - 1), 4, 4, 4),
              child: Text(it.title,
                  style: TextStyle(color: it.level == 1 ? p.ink : p.muted, fontWeight: it.level == 1 ? FontWeight.w600 : null)),
            ),
          ),
      ],
    );
  }
}

/// Unter dem Text: erkannte Namen als Etiketten und der Schalter fürs Erkennen.
class RecognizedNames extends StatelessWidget {
  const RecognizedNames({super.key, required this.entry, required this.text});
  final Entry entry;
  final String text;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final ids = <String>{};
    if (!entry.noAutoNames) {
      for (final h in store.nameMatcher(store.worldOfEntry(entry)).find(text, exceptId: entry.id)) {
        ids.add(h.entryId);
      }
    }
    final found = [for (final id in ids) ?store.entry(id)];
    if (found.isEmpty && !entry.noAutoNames) return const SizedBox.shrink();
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (found.isNotEmpty) Text(tr('Erkannt:'), style: TextStyle(fontSize: 12, color: p.muted)),
      for (final x in found)
        ActionChip(
          avatar: EntryAvatar(entry: x, size: 20),
          label: Text(x.title),
          visualDensity: VisualDensity.compact,
          onPressed: () => openEntry(context, x),
        ),
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: p.muted, visualDensity: VisualDensity.compact),
        onPressed: () {
          entry.noAutoNames = !entry.noAutoNames;
          store.saveEntry(entry);
        },
        icon: Icon(entry.noAutoNames ? Icons.toggle_off_outlined : Icons.toggle_on, size: 20),
        label: Text(tr('Namen erkennen'), style: const TextStyle(fontSize: 12)),
      ),
    ]);
  }
}

/// Weltdatum: Zeitalter wählen + Jahr eintippen. Zeitalter legt man pro Welt fest.
class _WorldDateEditor extends StatefulWidget {
  const _WorldDateEditor({super.key, required this.entry, required this.field});
  final Entry entry;
  final TypeField field;

  @override
  State<_WorldDateEditor> createState() => _WorldDateEditorState();
}

class _WorldDateEditorState extends State<_WorldDateEditor> {
  late final raw = widget.entry.fieldText(widget.field.id);
  late final parsed = WorldDate.parse(raw);
  late final year = TextEditingController(text: parsed?.year.toString() ?? '');
  late String? eraId = parsed?.eraId;
  Timer? _debounce;

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _save();
    }
    year.dispose();
    super.dispose();
  }

  void _save() {
    final store = AppScope.of(context);
    final y = int.tryParse(year.text.trim());
    final e = widget.entry;
    if (y == null) {
      // Leeres Jahr: Feld leeren; alter freier Text bleibt, solange nichts eingegeben wurde.
      if (year.text.trim().isEmpty && WorldDate.parse(e.fieldText(widget.field.id)) != null) {
        e.setField(widget.field.id, null);
        store.saveEntry(e);
      }
      return;
    }
    final v = WorldDate(eraId ?? '', y).raw;
    if (v == e.fieldText(widget.field.id)) return;
    e.setField(widget.field.id, v);
    store.saveEntry(e);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final w = store.world(store.worldOfEntry(widget.entry));
    final eras = w?.eras ?? const <Era>[];
    final oldText = parsed == null && raw.isNotEmpty ? raw : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(widget.field.name, style: TextStyle(fontSize: 12, color: p.muted)),
      const SizedBox(height: 4),
      Row(children: [
        SizedBox(
          width: 110,
          child: TextField(
            controller: year,
            keyboardType: const TextInputType.numberWithOptions(signed: true),
            decoration: InputDecoration(labelText: tr('Jahr'), isDense: true),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 600), _save);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: eras.any((x) => x.id == eraId) ? eraId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Zeitalter'), isDense: true),
            items: [
              for (final x in eras) DropdownMenuItem(value: x.id, child: Text(x.short.isEmpty ? x.name : '${x.name} (${x.short})')),
              DropdownMenuItem(value: '+', child: Text(tr('Zeitalter bearbeiten …'))),
            ],
            onChanged: (v) async {
              if (v == '+') {
                if (w != null) await showErasDialog(context, w);
                if (mounted) setState(() {});
                return;
              }
              eraId = v;
              _save();
            },
          ),
        ),
      ]),
      if (oldText != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(tr('Bisher: {0}', {'0': oldText}), style: TextStyle(fontSize: 12, color: p.muted)),
        ),
    ]);
  }
}
