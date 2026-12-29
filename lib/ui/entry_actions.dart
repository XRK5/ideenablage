import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import 'board.dart';
import 'data_actions.dart';
import 'menus.dart';
import 'theme.dart';
import 'worlds_ui.dart' show categoryLabel;

/// Was sich auf der Pinnwand mit einer oder mehreren Ideen tun lässt.
enum EntryAction { open, pin, done, category, tag, export, delete, select }

/// Menü einer Karte (Rechtsklick, am Handy halten).
Future<EntryAction?> showEntryMenu(BuildContext context, Offset global, List<Entry> entries, {required bool selecting}) async {
  final one = entries.length == 1;
  final key = await showIconMenu(context, global, [
    if (one) (key: 'open', icon: Icons.edit_outlined, label: tr('Öffnen')),
    entryActionEntry(EntryAction.pin, entries),
    entryActionEntry(EntryAction.done, entries),
    entryActionEntry(EntryAction.category, entries),
    entryActionEntry(EntryAction.tag, entries),
    if (!selecting) (key: 'select', icon: Icons.library_add_check_outlined, label: tr('Auswählen')),
    entryActionEntry(EntryAction.export, entries),
    entryActionEntry(EntryAction.delete, entries),
  ]);
  return key == null ? null : EntryAction.values.byName(key);
}

/// Symbol und Beschriftung, passend zum Stand der Ideen (Anheften bzw. Lösen …).
MenuEntry entryActionEntry(EntryAction a, List<Entry> entries) {
  final pinned = entries.isNotEmpty && entries.every((e) => e.pinned), done = entries.isNotEmpty && entries.every((e) => e.done);
  final (icon, label) = switch (a) {
    EntryAction.pin => pinned ? (Icons.push_pin, tr('Nicht mehr anheften')) : (Icons.push_pin_outlined, tr('Anheften')),
    EntryAction.done => done ? (Icons.check_circle, tr('Haken entfernen')) : (Icons.check_circle_outline, tr('Als erledigt abhaken')),
    EntryAction.category => (Icons.label_outline, tr('Kategorie ändern …')),
    EntryAction.tag => (Icons.tag, tr('Tag hinzufügen …')),
    EntryAction.export => (Icons.ios_share_outlined, tr('Exportieren')),
    EntryAction.delete => (Icons.delete_outline, tr('Löschen')),
    EntryAction.open || EntryAction.select => throw ArgumentError(a),
  };
  return (key: a.name, icon: icon, label: label);
}

/// Führt [a] für alle [entries] aus. true = getan (false: abgebrochen).
Future<bool> runEntryAction(BuildContext context, EntryAction a, List<Entry> entries) async {
  final store = AppScope.of(context);
  switch (a) {
    case EntryAction.pin:
      final on = !entries.every((e) => e.pinned);
      for (final e in entries) {
        if (e.pinned != on) await store.togglePinned(e);
      }
    case EntryAction.done:
      final on = !entries.every((e) => e.done);
      for (final e in entries) {
        await store.setEntryDone(e, on);
      }
    case EntryAction.category:
      final id = await _pickCategory(context, entries.every((e) => e.categoryId == entries.first.categoryId) ? entries.first.categoryId : null);
      if (id == null) return false;
      for (final e in entries.where((e) => e.categoryId != id)) {
        e.categoryId = id;
        await store.saveEntry(e);
      }
    case EntryAction.tag:
      final tag = await showDialog<String>(context: context, builder: (_) => _TagDialog(entries: entries));
      if (tag == null) return false;
      for (final e in entries) {
        await store.addTag(e, tag);
      }
    case EntryAction.export:
      final one = entries.length == 1 ? entries.single.title.trim() : tr('Ideen');
      await exportEntriesFlow(context, entries, one.isEmpty ? tr('Idee') : one);
    case EntryAction.delete:
      if (!await confirmDeleteEntries(context, entries.length)) return false;
      for (final e in entries) {
        await store.deleteEntry(e);
      }
    case EntryAction.open || EntryAction.select:
      throw ArgumentError(a);
  }
  return true;
}

Future<bool> confirmDeleteEntries(BuildContext context, int n) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(n == 1 ? tr('Eintrag löschen?') : tr('{n} Einträge löschen?', {'n': n})),
        content: Text(
          n == 1
              ? tr('Der Eintrag und alle angehängten Dateien werden entfernt.')
              : tr('Die Einträge und alle angehängten Dateien werden entfernt.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
        ],
      ),
    ) ??
    false;

Future<String?> _pickCategory(BuildContext context, String? current) {
  final store = AppScope.of(context);
  final p = Palette.of(context);
  return showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: Text(tr('Kategorie wählen')),
      children: [
        for (final k in store.allCategories)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, k.id),
            child: Row(
              children: [
                CircleAvatar(backgroundColor: p.category(k.color), radius: 5),
                const SizedBox(width: 12),
                Expanded(child: Text(categoryLabel(store, k), overflow: TextOverflow.ellipsis)),
                if (k.id == current) Icon(Icons.check, size: 18, color: p.accent),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Ein Tag für mehrere Ideen: neu eintippen oder einen vorhandenen antippen.
class _TagDialog extends StatefulWidget {
  const _TagDialog({required this.entries});
  final List<Entry> entries;

  @override
  State<_TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<_TagDialog> {
  String _text = '';

  void _done(String tag) {
    if (normalizeTag(tag).isNotEmpty) Navigator.pop(context, tag);
  }

  @override
  Widget build(BuildContext context) {
    final q = normalizeTag(_text);
    // Tags, die schon alle haben, helfen hier nicht.
    final known = [
      for (final t in AppScope.of(context).tagCounts.keys)
        if (t.contains(q) && !widget.entries.every((e) => e.tags.contains(t))) t,
    ];
    return AlertDialog(
      title: Text(tr('Tag hinzufügen')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _text = v),
              onSubmitted: _done,
              decoration: InputDecoration(hintText: tr('Tag'), prefixText: '#'),
            ),
            if (known.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in known.take(30))
                        ActionChip(
                          avatar: TagColorDot(tag: t, size: 12),
                          label: Text('#$t'),
                          onPressed: () => _done(t),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: q.isEmpty ? null : () => _done(_text), child: Text(tr('Hinzufügen'))),
      ],
    );
  }
}
