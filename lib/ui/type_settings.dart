import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../worldbuilding.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Einstellungen: Ideen-Typen (Steckbrief-Vorlagen) ansehen, ändern, eigene anlegen.
class TypeSettings extends StatelessWidget {
  const TypeSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Ein Typ gibt einer Idee einen Steckbrief mit festen Feldern. Gilt für alle Welten.'),
            style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
        const SizedBox(height: 8),
        for (final t in store.types)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(typeIcon(t), color: typeColor(context, t)),
            title: Text(t.name),
            subtitle: Text(tr('{0} Felder', {'0': t.fields.length})),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TypeEditor(type: t))),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () async {
            final t = await store.addType(tr('Neuer Typ'), worldColors[store.types.length % worldColors.length]);
            if (context.mounted) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TypeEditor(type: t)));
          },
          icon: const Icon(Icons.add, size: 18),
          label: Text(tr('Eigener Typ')),
        ),
      ],
    );
  }
}

class TypeEditor extends StatefulWidget {
  const TypeEditor({super.key, required this.type});
  final EntryType type;

  @override
  State<TypeEditor> createState() => _TypeEditorState();
}

class _TypeEditorState extends State<TypeEditor> {
  late EntryType t = widget.type.copy();
  late final name = TextEditingController(text: t.name);

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final store = AppScope.of(context);
    t.name = name.text.trim().isEmpty ? widget.type.name : name.text.trim();
    t.fields = [for (final f in t.fields) if (f.name.trim().isNotEmpty) f];
    await store.saveType(t);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _editField(TypeField? existing) async {
    final store = AppScope.of(context);
    final f = existing?.copy() ?? TypeField(id: store.newId(), name: '', kind: FieldKind.text);
    final n = TextEditingController(text: f.name);
    final opts = TextEditingController(text: f.options.join(', '));
    final result = await showDialog<TypeField>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? tr('Neues Feld') : tr('Feld bearbeiten')),
          content: SizedBox(
            width: 400,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: n, autofocus: true, decoration: InputDecoration(labelText: tr('Name'))),
              const SizedBox(height: 12),
              DropdownButtonFormField<FieldKind>(
                initialValue: f.kind,
                decoration: InputDecoration(labelText: tr('Art')),
                items: [for (final k in FieldKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
                onChanged: (k) => setState(() => f.kind = k ?? f.kind),
              ),
              if (f.kind == FieldKind.choice) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: opts,
                  decoration: InputDecoration(labelText: tr('Auswahl (mit Komma getrennt)')),
                ),
              ],
              if (f.kind == FieldKind.ref) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: f.refType ?? '',
                  decoration: InputDecoration(labelText: tr('Verweist auf')),
                  items: [
                    DropdownMenuItem(value: '', child: Text(tr('Jede Idee'))),
                    for (final x in store.types) DropdownMenuItem(value: x.id, child: Text(x.name)),
                  ],
                  onChanged: (v) => f.refType = v == null || v.isEmpty ? null : v,
                ),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(
              onPressed: () {
                f.name = n.text.trim();
                f.options = [for (final o in opts.text.split(',')) if (o.trim().isNotEmpty) o.trim()];
                Navigator.pop(ctx, f);
              },
              child: Text(tr('OK')),
            ),
          ],
        ),
      ),
    );
    if (result == null || result.name.isEmpty) return;
    setState(() {
      final i = t.fields.indexWhere((x) => x.id == result.id);
      if (i >= 0) {
        t.fields[i] = result;
      } else {
        t.fields.add(result);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final changedBuiltIn = t.isBuiltIn && widget.type.updatedAt.isAfter(DateTime(2001));
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Typ bearbeiten')),
        actions: [
          if (changedBuiltIn)
            TextButton(
              onPressed: () async {
                await store.resetType(t.id);
                if (context.mounted) Navigator.pop(context);
              },
              child: Text(tr('Zurücksetzen')),
            ),
          IconButton(
            tooltip: tr('Typ löschen'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(tr('Typ „{0}“ löschen?', {'0': t.name})),
                  content: Text(tr('Die Ideen bleiben erhalten, zeigen aber keinen Steckbrief mehr.')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
                  ],
                ),
              );
              if (ok != true) return;
              await store.deleteType(widget.type);
              if (context.mounted) Navigator.pop(context);
            },
          ),
          const SizedBox(width: 4),
          FilledButton(onPressed: _save, child: Text(tr('Speichern'))),
          const SizedBox(width: 12),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(controller: name, decoration: InputDecoration(labelText: tr('Name'))),
                const SizedBox(height: 16),
                Text(tr('Farbe'), style: TextStyle(fontSize: 13, color: p.muted)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, children: [
                  for (final c in {...worldColors, 0xFFA5B4FC, 0xFFF0ABFC})
                    InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: () => setState(() => t.color = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(color: t.color == c ? p.ink : Colors.transparent, width: 2),
                        ),
                      ),
                    ),
                ]),
                const SizedBox(height: 16),
                Text(tr('Symbol'), style: TextStyle(fontSize: 13, color: p.muted)),
                const SizedBox(height: 6),
                Wrap(spacing: 4, children: [
                  for (final e in typeIcons.entries)
                    IconButton(
                      isSelected: t.icon == e.key,
                      color: t.icon == e.key ? Color(t.color) : p.muted,
                      onPressed: () => setState(() => t.icon = e.key),
                      icon: Icon(e.value),
                    ),
                ]),
                const SizedBox(height: 16),
                Text(tr('Felder'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
                const SizedBox(height: 6),
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorderItem: (a, b) => setState(() => t.fields.insert(b, t.fields.removeAt(a))),
                  children: [
                    for (final (i, f) in t.fields.indexed)
                      ListTile(
                        key: ValueKey(f.id),
                        contentPadding: EdgeInsets.zero,
                        leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator)),
                        title: Text(f.name),
                        subtitle: Text([
                          f.kind.label,
                          if (f.kind == FieldKind.ref && f.refType != null) store.type(f.refType)?.name ?? '',
                          if (f.kind == FieldKind.choice) f.options.join(', '),
                        ].where((s) => s.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => _editField(f),
                        trailing: IconButton(
                          tooltip: tr('Feld entfernen'),
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() => t.fields.removeAt(i)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () => _editField(null),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Feld hinzufügen')),
                ),
                const SizedBox(height: 10),
                Text(tr('Entfernst du ein Feld, bleiben seine Werte in den Ideen gespeichert.'),
                    style: TextStyle(fontSize: 12, color: p.muted, height: 1.4)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
