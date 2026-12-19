import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../entry_filter.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'entry_page.dart';
import 'shell.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import 'worlds_ui.dart';
import '../i18n.dart';
import '../worldbuilding.dart';

/// Pinnwand: Karten aller Ideen, gefiltert nach Kategorie und Suche.
class BoardPage extends StatefulWidget {
  const BoardPage({
    super.key,
    required this.categoryId,
    required this.onCategory,
    required this.showCategoryChips,
    required this.openSettings,
    this.onSection,
  });
  final String? categoryId;
  final ValueChanged<String?> onCategory;

  /// Bereich wechseln (Handy: Lexikon und Beziehungsnetz über das Welt-Menü).
  final ValueChanged<Section>? onSection;
  final bool showCategoryChips;
  final VoidCallback openSettings;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  String query = '';

  /// Filter nach Ideen-Typ (null = alle).
  String? _type;

  Future<void> _newEntry() async {
    final store = AppScope.of(context);
    if (store.categories.isEmpty) {
      final c = await showCategoryDialog(context);
      if (c == null) return;
    }
    if (!mounted) return;
    final cat = widget.categoryId ?? store.categories.first.id;
    final e = await store.createEntry(cat);
    if (!mounted) return;
    await openEntry(context, e, isNew: true);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    var cat = widget.categoryId == null ? null : store.category(widget.categoryId!);
    // Kategorie aus einer anderen Welt (z. B. nach Weltwechsel): ganze Welt zeigen.
    if (cat != null && worldOfCategory(cat) != store.currentWorldId) cat = null;
    final q = query.trim().toLowerCase();
    final filter = store.filter;
    final typeCounts = store.typeCounts();
    if (_type != null && !typeCounts.containsKey(_type)) _type = null;
    var list = filter.apply(store.worldEntries(), categoryId: cat?.id, query: q);
    if (_type != null) list = list.where((e) => e.typeId == _type).toList();
    final groups = groupEntries(list, filter.sort, store.categories);
    final narrow = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      backgroundColor: p.ground,
      floatingActionButton: narrow
          ? FloatingActionButton(onPressed: _newEntry, tooltip: tr('Neue Idee'), child: const Icon(Icons.add))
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
                      if (widget.showCategoryChips)
                        _worldMenu(context, store, cat?.name ?? (store.hasSeveralWorlds ? store.currentWorld.name : tr('Alle Ideen')), narrow)
                      else
                        Text(cat?.name ?? (store.hasSeveralWorlds ? store.currentWorld.name : tr('Alle Ideen')),
                            style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
                      const SizedBox(height: 4),
                      Text(countLabel(list.length, tr('1 Eintrag'), tr('{n} Einträge')),
                          style: TextStyle(fontSize: 14, color: p.muted)),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: narrow ? MediaQuery.sizeOf(context).width - 132 : 280,
                        height: 44,
                        child: TextField(
                          onChanged: (v) => setState(() => query = v),
                          decoration: InputDecoration(
                            hintText: tr('Ideen durchsuchen…'),
                            prefixIcon: Icon(Icons.search, size: 20),
                            contentPadding: EdgeInsets.symmetric(horizontal: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: tr('Sortieren und Filtern'),
                        onPressed: () => showFilterSheet(context),
                        icon: Badge(
                          isLabelVisible: filter.activeCount > 0,
                          label: Text('${filter.activeCount}'),
                          child: const Icon(Icons.tune),
                        ),
                      ),
                      if (widget.showCategoryChips) ...[
                        SyncIconButton(openSettings: widget.openSettings),
                      ],
                      if (!narrow) ...[
                        const SizedBox(width: 12),
                        FilledButton.icon(onPressed: _newEntry, icon: const Icon(Icons.add, size: 18), label: Text(tr('Neue Idee'))),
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
                    _chip(context, tr('Alle'), null, p.muted),
                    for (final c in store.categories) _chip(context, c.name, c, p.category(c.color)),
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text(tr('Kategorie')),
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
          if (typeCounts.isNotEmpty)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tr('Alle Typen')),
                        selected: _type == null,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _type = null),
                      ),
                    ),
                    for (final t in store.types.where((t) => typeCounts.containsKey(t.id)))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          avatar: Icon(typeIcon(t), size: 16, color: typeColor(context, t)),
                          label: Text('${t.name} ${typeCounts[t.id]}'),
                          selected: _type == t.id,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _type = _type == t.id ? null : t.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (filter.activeCount > 0 || filter.sort != EntrySort.category)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, 4, narrow ? 16 : 32, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (filter.sort != EntrySort.category)
                      InputChip(
                        avatar: const Icon(Icons.sort, size: 16),
                        label: Text(filter.sort.label),
                        onPressed: () => showFilterSheet(context),
                        onDeleted: () => store.updateFilter((f) => f.sort = EntrySort.category),
                      ),
                    for (final t in filter.tags)
                      InputChip(
                        label: Text('#$t'),
                        onDeleted: () => store.updateFilter((f) => f.tags.remove(t)),
                      ),
                    if (filter.onlyFiles)
                      InputChip(label: Text(tr('Mit Dateien')), onDeleted: () => store.updateFilter((f) => f.onlyFiles = false)),
                    if (filter.onlyImages)
                      InputChip(label: Text(tr('Mit Bildern')), onDeleted: () => store.updateFilter((f) => f.onlyImages = false)),
                    if (filter.onlyReminder)
                      InputChip(
                          label: Text(tr('Mit Erinnerung')), onDeleted: () => store.updateFilter((f) => f.onlyReminder = false)),
                    if (filter.activeCount > 0)
                      TextButton(onPressed: () => store.updateFilter((f) => f.clear()), child: Text(tr('Filter zurücksetzen'))),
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
                    q.isNotEmpty || filter.activeCount > 0 ? tr('Keine Einträge gefunden.') : tr('Noch keine Ideen hier. Lege mit „Neue Idee“ die erste an.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, fontSize: 15),
                  ),
                ),
              ),
            )
          else
            for (final (i, g) in groups.indexed) ...[
              if (g.title.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, i == 0 ? 8 : 20, narrow ? 16 : 32, 0),
                  sliver: SliverToBoxAdapter(child: _groupHeading(context, g)),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, 8, narrow ? 16 : 32,
                    i == groups.length - 1 ? 96 : 0),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: narrow ? 220 : 280,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    mainAxisExtent: 286,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (ctx, k) => filter.sort.draggable
                        ? _MovableCard(key: ValueKey(g.entries[k].id), entry: g.entries[k])
                        : EntryCard(entry: g.entries[k]),
                    childCount: g.entries.length,
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _groupHeading(BuildContext context, EntryGroup g) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final cat = g.categoryId == null ? null : store.category(g.categoryId!);
    return Row(
      children: [
        if (cat != null) ...[CircleAvatar(backgroundColor: p.category(cat.color), radius: 5), const SizedBox(width: 8)],
        if (g.tag != null) ...[TagColorDot(tag: g.tag!, size: 10), const SizedBox(width: 8)],
        Text(g.title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.ink)),
        const SizedBox(width: 8),
        Text('${g.entries.length}', style: TextStyle(fontSize: 13, color: p.muted)),
        const SizedBox(width: 12),
        Expanded(child: Divider(color: p.line, height: 1)),
      ],
    );
  }

  /// Handy: Titel mit Welt-Menü (Welt wechseln, neue Welt, Lexikon, Beziehungsnetz).
  Widget _worldMenu(BuildContext context, AppStore store, String title, bool narrow) {
    final p = Palette.of(context);
    return PopupMenuButton<String>(
      tooltip: tr('Welt wechseln'),
      position: PopupMenuPosition.under,
      onSelected: (v) async {
        if (v == '+') {
          final w = await showWorldDialog(context);
          if (w != null) {
            store.currentWorldId = w.id;
            widget.onCategory(null);
          }
        } else if (v == 'lex') {
          widget.onSection?.call(Section.lexicon);
        } else if (v == 'net') {
          widget.onSection?.call(Section.relations);
        } else if (v == 'time') {
          widget.onSection?.call(Section.timeline);
        } else if (v == 'maps') {
          widget.onSection?.call(Section.maps);
        } else if (v == 'edit') {
          await showWorldDialog(context, existing: store.currentWorld);
        } else {
          store.currentWorldId = v;
          widget.onCategory(null);
        }
      },
      itemBuilder: (c) => [
        for (final w in store.worlds)
          CheckedPopupMenuItem(value: w.id, checked: w.id == store.currentWorldId, child: Text(w.name)),
        const PopupMenuDivider(),
        PopupMenuItem(value: '+', child: ListTile(leading: const Icon(Icons.add), title: Text(tr('Neue Welt')))),
        PopupMenuItem(value: 'edit', child: ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('Welt bearbeiten')))),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'lex', child: ListTile(leading: const Icon(Icons.menu_book_outlined), title: Text(tr('Lexikon')))),
        PopupMenuItem(value: 'net', child: ListTile(leading: const Icon(Icons.hub_outlined), title: Text(tr('Beziehungsnetz')))),
        PopupMenuItem(value: 'time', child: ListTile(leading: const Icon(Icons.timeline_outlined), title: Text(tr('Zeitleiste')))),
        PopupMenuItem(value: 'maps', child: ListTile(leading: const Icon(Icons.map_outlined), title: Text(tr('Landkarten')))),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(title,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
          ),
          Icon(Icons.expand_more, color: p.muted),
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

/// Öffnet eine Idee. Mit [replace] ersetzt sie die gerade offene Idee (verknüpfte Ideen öffnen sich
/// so nicht immer weiter verschachtelt; „Zurück“ führt dorthin, wo die erste Idee geöffnet wurde).
Future<void> openEntry(BuildContext context, Entry e, {bool isNew = false, bool replace = false}) async {
  final store = AppScope.of(context);
  final route = MaterialPageRoute<void>(builder: (_) => EntryPage(entryId: e.id, isNew: isNew));
  if (replace) {
    await Navigator.of(context).pushReplacement(route);
    return;
  }
  await Navigator.of(context).push(route);
  // Leere neue Einträge nicht aufheben
  final cur = store.entry(e.id);
  if (cur != null && !cur.deleted && cur.isEmpty) await store.deleteEntry(cur);
}

String relativeDate(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return tr('Heute');
  if (diff == 1) return tr('Gestern');
  if (d.year == now.year) return DateFormat(tr('d. MMM')).format(d);
  return DateFormat(tr('d. MMM yyyy')).format(d);
}

/// Karte, die sich auf der Pinnwand an eine andere Stelle ziehen lässt
/// (am PC einfach ziehen, am Handy lange drücken und ziehen).
class _MovableCard extends StatefulWidget {
  const _MovableCard({super.key, required this.entry});
  final Entry entry;

  @override
  State<_MovableCard> createState() => _MovableCardState();
}

class _MovableCardState extends State<_MovableCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final touch = Platform.isAndroid || Platform.isIOS;
    return LayoutBuilder(
      builder: (context, box) {
        final card = EntryCard(entry: widget.entry);
        final feedback = Material(
          color: Colors.transparent,
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(width: box.maxWidth, height: box.maxHeight, child: Opacity(opacity: 0.9, child: card)),
        );
        final placeholder = Opacity(opacity: 0.3, child: card);
        final drag = touch
            ? LongPressDraggable<String>(
                data: widget.entry.id,
                feedback: feedback,
                childWhenDragging: placeholder,
                child: card,
              )
            : Draggable<String>(
                data: widget.entry.id,
                feedback: feedback,
                childWhenDragging: placeholder,
                child: card,
              );
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) {
            final ok = d.data != widget.entry.id;
            if (ok != _hover) setState(() => _hover = ok);
            return ok;
          },
          onLeave: (_) => setState(() => _hover = false),
          onAcceptWithDetails: (d) {
            setState(() => _hover = false);
            store.moveEntry(d.data, widget.entry.id);
          },
          builder: (context, _, _) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: _hover ? Border.all(color: p.accent, width: 3) : null,
            ),
            child: drag,
          ),
        );
      },
    );
  }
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
    final type = store.typeOf(entry);
    final image = type != null ? portraitOf(store, entry) : entry.files.where(isImageFile).firstOrNull;
    final n = entry.files.length;
    final links = store.linkedEntries(entry).length;

    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openEntry(context, entry),
        // Langes Drücken gehört am Handy dem Verschieben (LongPressDraggable), Anheften geht in der Idee.
        // Am PC heftet ein Rechtsklick an.
        onSecondaryTap: () => _togglePin(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 120,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  image != null
                      ? Image(
                          image: thumbnailImage(store.filePath(entry, image), 800),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _placeholder(color),
                        )
                      : type != null
                          ? Container(
                              color: Color(type.color).withValues(alpha: .14),
                              alignment: Alignment.center,
                              child: EntryAvatar(entry: entry, size: 64),
                            )
                          : _placeholder(color),
                  if (entry.done)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(99)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle, size: 14, color: p.muted),
                            const SizedBox(width: 4),
                            Text(tr('Erledigt {0}', {'0': relativeDate(entry.doneAt!)}),
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.muted)),
                          ],
                        ),
                      ),
                    ),
                  if (entry.pinned)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Tooltip(
                        message: tr('Angeheftet'),
                        child: CircleAvatar(
                          radius: 14,
                          backgroundColor: p.card,
                          child: Icon(Icons.push_pin, size: 16, color: color),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      clipBehavior: Clip.hardEdge,
                      children: [
                        if (cat != null) CategoryChip(name: cat.name, color: color),
                        if (type != null) TypeChip(type: type),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      entry.title.isEmpty ? tr('Ohne Titel') : entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: p.ink,
                        decoration: entry.done ? TextDecoration.lineThrough : null,
                        decorationColor: p.muted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Text(
                        entry.text,
                        maxLines: entry.tags.isEmpty ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, height: 1.4, color: p.muted),
                      ),
                    ),
                    if (entry.tags.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 24,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final t in entry.tags)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: TagChip(
                                  tag: t,
                                  onTap: () => store.updateFilter((f) => f.tags.add(t)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    Divider(height: 12, color: p.line),
                    Row(
                      children: [
                        Tooltip(
                          message: entry.done ? tr('Haken entfernen') : tr('Als erledigt abhaken'),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(99),
                            onTap: () => store.setEntryDone(entry, !entry.done),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Icon(entry.done ? Icons.check_circle : Icons.radio_button_unchecked,
                                  size: 18, color: entry.done ? p.kind(DayItemKind.event) : p.muted),
                            ),
                          ),
                        ),
                        Text(relativeDate(entry.createdAt), style: TextStyle(fontSize: 12, color: p.muted)),
                        const Spacer(),
                        if (links > 0) ...[
                          Icon(Icons.link, size: 14, color: p.muted),
                          Text(' $links', style: TextStyle(fontSize: 12, color: p.muted)),
                          const SizedBox(width: 8),
                        ],
                        if (entry.reminderAt != null) ...[
                          Icon(Icons.notifications_active_outlined, size: 14, color: p.reminder),
                          const SizedBox(width: 8),
                        ],
                        Text(n == 0 ? tr('Nur Text') : (n == 1 ? tr('1 Datei') : tr('{n} Dateien', {'n': n})),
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
    if (!entry.done) return card;
    // Erledigt: grau und etwas blasser.
    return Opacity(opacity: .6, child: ColorFiltered(colorFilter: greyscale, child: card));
  }

  void _togglePin(BuildContext context) {
    final store = AppScope.of(context);
    store.togglePinned(entry);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(entry.pinned ? tr('Angeheftet: steht jetzt oben.') : tr('Nicht mehr angeheftet.')),
        duration: const Duration(seconds: 2),
      ));
  }

  Widget _placeholder(Color color) => Container(
        color: color.withValues(alpha: .12),
        child: Icon(entry.files.isEmpty ? Icons.notes_outlined : Icons.attach_file, color: color, size: 32),
      );
}

/// Farbfilter für Erledigtes: nimmt die Farben heraus.
/// Vorschaubild, das in beiden Richtungen höchstens [max] Pixel groß geladen wird.
/// Nur die Breite zu begrenzen reicht nicht: ein sehr langes Bild (z. B. Bildschirmfoto einer
/// ganzen Webseite) wird sonst zehntausende Pixel hoch, was auf manchen Handys die Grafik
/// überfordert (ganzer Bildschirm schwarz).
ImageProvider thumbnailImage(String path, int max) =>
    ResizeImage(FileImage(File(path)), width: max, height: max, policy: ResizeImagePolicy.fit);

const greyscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
]);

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

/// Kleines Tag-Etikett, z. B. auf Karten. Ein Tipp darauf filtert nach dem Tag.
/// Hat der Tag eine Farbe, wird das Etikett darin eingefärbt.
class TagChip extends StatelessWidget {
  const TagChip({super.key, required this.tag, this.onTap});
  final String tag;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final color = tagColorOf(context, tag);
    return Material(
      color: color == null ? p.line.withValues(alpha: .5) : color.withValues(alpha: .16),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text('#$tag',
              style: TextStyle(
                fontSize: 11,
                color: color ?? p.ink,
                fontWeight: color == null ? FontWeight.normal : FontWeight.w600,
              )),
        ),
      ),
    );
  }
}

/// Farbe eines Tags für die Anzeige (im Dunkelmodus aufgehellt), null = keine gewählt.
Color? tagColorOf(BuildContext context, String tag) {
  final c = AppScope.of(context).tagColor(tag);
  return c == null ? null : Palette.of(context).category(c);
}

/// Farbpunkt eines Tags (grau umrandet, wenn keine Farbe gewählt ist).
class TagColorDot extends StatelessWidget {
  const TagColorDot({super.key, required this.tag, this.size = 14});
  final String tag;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final color = tagColorOf(context, tag);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: color == null ? Border.all(color: p.muted, width: 1.5) : null,
      ),
    );
  }
}

/// Fenster zum Auswählen der Tag-Farbe (gleiche Palette wie bei den Kategorien).
Future<void> pickTagColor(BuildContext context, String tag) async {
  final store = AppScope.of(context);
  final current = store.tagColor(tag);
  final picked = await showDialog<int>(
    context: context,
    builder: (c) {
      final p = Palette.of(c);
      return AlertDialog(
        title: Text(tr('Farbe für #{tag}', {'tag': tag})),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final col in categoryColors)
              Semantics(
                label: tr('Farbe'),
                selected: col == current,
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => Navigator.pop(c, col),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.category(col),
                      shape: BoxShape.circle,
                      border: Border.all(color: col == current ? p.ink : Colors.transparent, width: 3),
                    ),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          if (current != null) TextButton(onPressed: () => Navigator.pop(c, 0), child: Text(tr('Keine Farbe'))),
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
        ],
      );
    },
  );
  if (picked == null) return;
  await store.setTagColor(tag, picked == 0 ? null : picked);
}

/// Fenster „Sortieren und Filtern“ (auf dem Handy von unten, am PC als Dialog).
Future<void> showFilterSheet(BuildContext context) {
  Widget content(BuildContext ctx) => ListenableBuilder(
        listenable: AppScope.of(context),
        builder: (ctx, _) {
          final store = AppScope.of(context);
          final f = store.filter;
          final p = Palette.of(ctx);
          final tags = store.tagCounts;
          Widget heading(String t) => Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Text(t, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink)),
              );
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                heading(tr('Sortieren')),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in EntrySort.values)
                      ChoiceChip(
                        label: Text(s.label),
                        selected: f.sort == s,
                        onSelected: (_) => store.updateFilter((x) => x.sort = s),
                      ),
                  ],
                ),
                Text(tr('Angeheftete stehen oben. Karten lassen sich verschieben.'),
                    style: TextStyle(fontSize: 12, color: p.muted)),
                heading(tr('Nur Ideen …')),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      label: Text(tr('mit Dateien')),
                      selected: f.onlyFiles,
                      onSelected: (v) => store.updateFilter((x) => x.onlyFiles = v),
                    ),
                    FilterChip(
                      label: Text(tr('mit Bildern')),
                      selected: f.onlyImages,
                      onSelected: (v) => store.updateFilter((x) => x.onlyImages = v),
                    ),
                    FilterChip(
                      label: Text(tr('mit Erinnerung')),
                      selected: f.onlyReminder,
                      onSelected: (v) => store.updateFilter((x) => x.onlyReminder = v),
                    ),
                  ],
                ),
                heading(tr('Tags')),
                if (tags.isEmpty)
                  Text(tr('Noch keine Tags. Vergeben kannst du sie in einer Idee.'),
                      style: TextStyle(fontSize: 13, color: p.muted))
                else ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tags.entries)
                        FilterChip(
                          avatar: TagColorDot(tag: t.key, size: 12),
                          label: Text('#${t.key} (${t.value})'),
                          selected: f.tags.contains(t.key),
                          onSelected: (v) => store.updateFilter((x) => v ? x.tags.add(t.key) : x.tags.remove(t.key)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Alle Tags'))),
                      ButtonSegment(value: true, label: Text(tr('Mindestens ein Tag'))),
                    ],
                    selected: {f.anyTag},
                    onSelectionChanged: (v) => store.updateFilter((x) => x.anyTag = v.first),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  children: [
                    TextButton(
                      onPressed: f.activeCount == 0 ? null : () => store.updateFilter((x) => x.clear()),
                      child: Text(tr('Filter zurücksetzen')),
                    ),
                    const Spacer(),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Fertig'))),
                  ],
                ),
              ],
            ),
          );
        },
      );

  if (MediaQuery.sizeOf(context).width < 600) {
    // SafeArea: am Handy liegen die Knöpfe sonst unter der Android-Leiste (Zurück, Start, Übersicht).
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(top: false, child: content(ctx)),
    );
  }
  return showDialog(
    context: context,
    builder: (ctx) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Text(tr('Sortieren und Filtern'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            Flexible(child: content(ctx)),
          ],
        ),
      ),
    ),
  );
}
