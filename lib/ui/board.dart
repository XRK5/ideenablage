import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'entry_page.dart';
import 'shell.dart';
import 'sync_widgets.dart';
import 'theme.dart';

/// Pinnwand: Karten aller Ideen, gefiltert nach Kategorie und Suche.
class BoardPage extends StatefulWidget {
  const BoardPage({super.key, required this.categoryId, required this.onCategory, required this.showCategoryChips, required this.openSettings});
  final String? categoryId;
  final ValueChanged<String?> onCategory;
  final bool showCategoryChips;
  final VoidCallback openSettings;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  String query = '';

  Future<void> _newEntry() async {
    final store = AppScope.of(context);
    final cat = widget.categoryId ?? store.categories.first.id;
    final e = await store.createEntry(cat);
    if (!mounted) return;
    await openEntry(context, e, isNew: true);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final cat = widget.categoryId == null ? null : store.category(widget.categoryId!);
    final q = query.trim().toLowerCase();
    final list = store.entries
        .where((e) => cat == null || e.categoryId == cat.id)
        .where((e) => q.isEmpty || '${e.title} ${e.text} ${e.files.join(' ')}'.toLowerCase().contains(q))
        .toList();
    final narrow = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      backgroundColor: p.ground,
      floatingActionButton: narrow
          ? FloatingActionButton(onPressed: _newEntry, tooltip: 'Neue Idee', child: const Icon(Icons.add))
          : null,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, narrow ? 16 : 28, narrow ? 16 : 32, 16),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(cat?.name ?? 'Alle Ideen',
                          style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
                      const SizedBox(height: 4),
                      Text('${list.length} ${list.length == 1 ? 'Eintrag' : 'Einträge'}',
                          style: TextStyle(fontSize: 14, color: p.muted)),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: narrow ? MediaQuery.sizeOf(context).width - 84 : 280,
                        height: 44,
                        child: TextField(
                          onChanged: (v) => setState(() => query = v),
                          decoration: const InputDecoration(
                            hintText: 'Ideen durchsuchen…',
                            prefixIcon: Icon(Icons.search, size: 20),
                            contentPadding: EdgeInsets.symmetric(horizontal: 12),
                          ),
                        ),
                      ),
                      if (widget.showCategoryChips) ...[
                        const SizedBox(width: 4),
                        SyncIconButton(openSettings: widget.openSettings),
                      ],
                      if (!narrow) ...[
                        const SizedBox(width: 12),
                        FilledButton.icon(onPressed: _newEntry, icon: const Icon(Icons.add, size: 18), label: const Text('Neue Idee')),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (widget.showCategoryChips)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _chip(context, 'Alle', null, p.muted),
                    for (final c in store.categories) _chip(context, c.name, c, p.category(c.color)),
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: const Text('Kategorie'),
                        onPressed: () async {
                          final c = await showCategoryDialog(context);
                          if (c != null) widget.onCategory(c.id);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (list.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    q.isNotEmpty ? 'Keine Einträge gefunden.' : 'Noch keine Ideen hier. Lege mit „Neue Idee“ die erste an.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, fontSize: 15),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, 8, narrow ? 16 : 32, 96),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: narrow ? 220 : 280,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  mainAxisExtent: 286,
                ),
                delegate: SliverChildBuilderDelegate(
                  (ctx, i) => EntryCard(entry: list[i]),
                  childCount: list.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, IdeaCategory? c, Color color) {
    final selected = widget.categoryId == c?.id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        avatar: CircleAvatar(backgroundColor: color, radius: 5),
        showCheckmark: false,
        onSelected: (_) => widget.onCategory(c?.id),
      ),
    );
  }
}

Future<void> openEntry(BuildContext context, Entry e, {bool isNew = false}) async {
  final store = AppScope.of(context);
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => EntryPage(entryId: e.id, isNew: isNew)));
  // Leere neue Einträge nicht aufheben
  final cur = store.entry(e.id);
  if (cur != null && !cur.deleted && cur.isEmpty) await store.deleteEntry(cur);
}

String relativeDate(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Heute';
  if (diff == 1) return 'Gestern';
  if (d.year == now.year) return DateFormat('d. MMM').format(d);
  return DateFormat('d. MMM yyyy').format(d);
}

class EntryCard extends StatelessWidget {
  const EntryCard({super.key, required this.entry});
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final cat = store.category(entry.categoryId);
    final color = cat == null ? p.muted : p.category(cat.color);
    final image = entry.files.where(isImageFile).firstOrNull;
    final n = entry.files.length;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openEntry(context, entry),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 120,
              child: image != null
                  ? Image.file(
                      File(store.filePath(entry, image)),
                      fit: BoxFit.cover,
                      cacheWidth: 600,
                      errorBuilder: (_, _, _) => _placeholder(color),
                    )
                  : _placeholder(color),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (cat != null) CategoryChip(name: cat.name, color: color),
                    const SizedBox(height: 8),
                    Text(
                      entry.title.isEmpty ? 'Ohne Titel' : entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.25, color: p.ink),
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Text(
                        entry.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, height: 1.4, color: p.muted),
                      ),
                    ),
                    Divider(height: 12, color: p.line),
                    Row(
                      children: [
                        Text(relativeDate(entry.createdAt), style: TextStyle(fontSize: 12, color: p.muted)),
                        const Spacer(),
                        if (entry.reminderAt != null) ...[
                          Icon(Icons.notifications_active_outlined, size: 14, color: p.reminder),
                          const SizedBox(width: 8),
                        ],
                        Text(n == 0 ? 'Nur Text' : (n == 1 ? '1 Datei' : '$n Dateien'),
                            style: TextStyle(fontSize: 12, color: p.muted)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(Color color) => Container(
        color: color.withValues(alpha: .12),
        child: Icon(entry.files.isEmpty ? Icons.notes_outlined : Icons.attach_file, color: color, size: 32),
      );
}

class CategoryChip extends StatelessWidget {
  const CategoryChip({super.key, required this.name, required this.color});
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(99)),
        child: Text(name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}
