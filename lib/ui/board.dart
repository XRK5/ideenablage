import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../entry_filter.dart';
import '../main.dart';
import '../models.dart';
import '../search.dart';
import '../store.dart';
import 'entry_actions.dart';
import 'entry_card.dart';
import 'entry_page.dart';
import 'file_drop.dart';
import 'nav.dart';
import 'shell.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import 'view_memory.dart';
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
    this.onSearch,
  });
  final String? categoryId;
  final ValueChanged<String?> onCategory;
  final bool showCategoryChips;
  final VoidCallback openSettings;

  /// Schnellsuche über alles (am Handy im Welt-Menü, am PC in der Seitenleiste).
  final VoidCallback? onSearch;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  ViewMemory? _memory;
  ViewMemory get _mem => _memory!;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final ScrollController _scroll;

  /// Welt und Kategorie, für die gerade gescrollt wird (jede merkt sich ihre Stelle).
  String _place = '';

  /// Markierte Karten (leer = es wird nichts markiert).
  final Set<String> _picked = {};

  /// Zuletzt einzeln markierte Karte: Umschalt + Klick markiert alles bis dorthin.
  String? _anchor;

  /// Gezeigte Ideen in der Reihenfolge auf der Pinnwand.
  List<Entry> _shown = const [];

  String _placeOf(AppStore store) => '${store.currentWorldId}|${widget.categoryId ?? ''}';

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
    final store = AppScope.of(context);
    _memory = ViewMemory.of(store);
    _search.text = _mem.wallQuery;
    _place = _placeOf(store);
    _scroll = ScrollController(initialScrollOffset: _mem.wallScroll[_place] ?? 0)
      ..addListener(() => _mem.wallScroll[_place] = _scroll.offset);
  }

  @override
  void dispose() {
    if (pageBack == _onBack) pageBack = null;
    if (pageFind == _onFind) pageFind = null;
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Zurück: erst die Markierung aufheben, dann die Suche leeren.
  bool _onBack() {
    if (_picked.isNotEmpty) {
      setState(_picked.clear);
    } else if (_search.text.isNotEmpty) {
      _setQuery('');
    } else {
      return false;
    }
    return true;
  }

  void _onFind() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _searchFocus.requestFocus();
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
  }

  void _setQuery(String v) {
    if (_search.text != v) _search.text = v;
    setState(() => _mem.wallQuery = v);
  }

  /// Andere Welt oder Kategorie: dort weiter, wo man zuletzt war.
  void _followPlace(AppStore store) {
    final now = _placeOf(store);
    if (now == _place) return;
    _place = now;
    _picked.clear();
    final to = _mem.wallScroll[now] ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(to.clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  /// Neue Idee, gleich mit [files], wenn etwas auf die Pinnwand gezogen oder eingefügt wurde.
  Future<void> _newEntry([Incoming? files]) async {
    final store = AppScope.of(context);
    if (store.categories.isEmpty) {
      final c = await showCategoryDialog(context);
      if (c == null) return;
    }
    if (!mounted) return;
    final cat = widget.categoryId ?? store.categories.first.id;
    final e = await store.createEntry(cat);
    if (files != null && mounted) await addIncoming(context, e, files);
    if (!mounted) return;
    await openEntry(context, e, isNew: true);
  }

  // ---- Markieren ----

  void _tap(Entry e) {
    final kb = HardwareKeyboard.instance;
    final range = kb.isShiftPressed && _anchor != null && _picked.isNotEmpty;
    if (_picked.isEmpty && !kb.isControlPressed && !kb.isMetaPressed && !kb.isShiftPressed) {
      openEntry(context, e);
      return;
    }
    setState(() {
      if (range) {
        final a = _shown.indexWhere((x) => x.id == _anchor), b = _shown.indexOf(e);
        if (a >= 0) _picked.addAll([for (final x in _shown.sublist(math.min(a, b), math.max(a, b) + 1)) x.id]);
        return;
      }
      _anchor = e.id;
      if (!_picked.remove(e.id)) _picked.add(e.id);
    });
  }

  List<Entry> get _pickedEntries => [for (final e in _shown) if (_picked.contains(e.id)) e];

  Future<void> _menu(Entry e, Offset at) async {
    final list = _picked.contains(e.id) ? _pickedEntries : [e];
    final a = await showEntryMenu(context, at, list, selecting: _picked.isNotEmpty);
    if (!mounted || a == null) return;
    if (a == EntryAction.open) {
      await openEntry(context, e);
    } else if (a == EntryAction.select) {
      setState(() => _picked.add(_anchor = e.id));
    } else {
      await runEntryAction(context, a, list);
    }
  }

  /// Leiste unten, solange Karten markiert sind.
  Widget _pickBar(Palette p, bool narrow) {
    final list = _pickedEntries;
    final all = list.length == _shown.length;
    Widget action(EntryAction a) {
      final m = entryActionEntry(a, list);
      return IconButton(tooltip: m.label, onPressed: () => runEntryAction(context, a, list), icon: Icon(m.icon, size: 22));
    }

    return Material(
      color: p.card,
      elevation: 6,
      shadowColor: Colors.black38,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.line)),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(tooltip: tr('Auswahl aufheben'), onPressed: () => setState(_picked.clear), icon: const Icon(Icons.close, size: 22)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(narrow ? '${list.length}' : tr('{n} ausgewählt', {'n': list.length}),
                  style: TextStyle(fontWeight: FontWeight.w600, color: p.ink)),
            ),
            if (!narrow)
              IconButton(
                tooltip: tr('Alle auswählen'),
                onPressed: all ? null : () => setState(() => _picked.addAll([for (final e in _shown) e.id])),
                icon: const Icon(Icons.select_all, size: 22),
              ),
            for (final a in const [EntryAction.category, EntryAction.tag, EntryAction.pin, EntryAction.done, EntryAction.export, EntryAction.delete])
              action(a),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    _followPlace(store);
    var cat = widget.categoryId == null ? null : store.category(widget.categoryId!);
    // Kategorie aus einer anderen Welt (z. B. nach Weltwechsel): ganze Welt zeigen.
    if (cat != null && store.categoryWorld(cat) != store.currentWorldId) cat = null;
    final filter = store.filter;
    final typeCounts = store.typeCounts();
    if (_mem.wallType != null && !typeCounts.containsKey(_mem.wallType)) _mem.wallType = null;
    final type = _mem.wallType;
    var list = filter.apply(store.worldEntries(), categoryId: cat?.id, query: _mem.wallQuery, textOf: store.searchText);
    if (type != null) list = list.where((e) => e.typeId == type).toList();
    final groups = groupEntries(list, filter.sort, store.categories);
    _shown = [for (final g in groups) ...g.entries];
    if (_picked.isNotEmpty) _picked.retainAll({for (final e in _shown) e.id});
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 32.0;
    final heading = cat?.name ?? (store.hasSeveralWorlds ? store.currentWorld.name : tr('Alle Ideen'));

    final titleAndCount = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showCategoryChips)
          _worldMenu(context, store, heading, narrow)
        else
          Text(heading, style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
        const SizedBox(height: 4),
        Text(countLabel(list.length, tr('1 Eintrag'), tr('{n} Einträge')), style: TextStyle(fontSize: 14, color: p.muted)),
      ],
    );
    final search = SizedBox(
      height: 44,
      child: TextField(
        controller: _search,
        focusNode: _searchFocus,
        onChanged: _setQuery,
        decoration: InputDecoration(
          hintText: tr('Ideen durchsuchen…'),
          prefixIcon: Icon(Icons.search, size: 20),
          suffixIcon: _mem.wallQuery.isEmpty
              ? null
              : IconButton(tooltip: tr('Suche leeren'), onPressed: () => _setQuery(''), icon: const Icon(Icons.close, size: 18)),
          contentPadding: EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
    final filterButton = IconButton(
      tooltip: tr('Sortieren und Filtern'),
      onPressed: () => showFilterSheet(context),
      icon: Badge(
        isLabelVisible: filter.activeCount > 0,
        label: Text('${filter.activeCount}'),
        child: const Icon(Icons.tune),
      ),
    );
    final newButton = FilledButton.icon(onPressed: () => _newEntry(), icon: const Icon(Icons.add, size: 18), label: Text(tr('Neue Idee')));

    final page = Scaffold(
      backgroundColor: p.ground,
      floatingActionButton: narrow && _picked.isEmpty
          ? FloatingActionButton(onPressed: () => _newEntry(), tooltip: tr('Neue Idee'), child: const Icon(Icons.add))
          : null,
      body: Stack(
        children: [
          Positioned.fill(
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, narrow ? 16 : 28, side, 16),
                  sliver: SliverToBoxAdapter(
                    child: widget.showCategoryChips
                        ? Column(
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: titleAndCount),
                                  SyncIconButton(openSettings: widget.openSettings),
                                  const SettingsGear(),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(child: search),
                                  const SizedBox(width: 4),
                                  filterButton,
                                  if (!narrow) ...[const SizedBox(width: 12), newButton],
                                ],
                              ),
                            ],
                          )
                        : Wrap(
                            spacing: 16,
                            runSpacing: 12,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              titleAndCount,
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(width: 280, child: search),
                                  const SizedBox(width: 4),
                                  filterButton,
                                  const SizedBox(width: 12),
                                  newButton,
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
                        padding: EdgeInsets.symmetric(horizontal: side),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(tr('Alle Typen')),
                              selected: type == null,
                              showCheckmark: false,
                              onSelected: (_) => setState(() => _mem.wallType = null),
                            ),
                          ),
                          for (final t in store.types.where((t) => typeCounts.containsKey(t.id)))
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: Icon(typeIcon(t), size: 16, color: typeColor(context, t)),
                                label: Text('${t.name} ${typeCounts[t.id]}'),
                                selected: type == t.id,
                                showCheckmark: false,
                                onSelected: (_) => setState(() => _mem.wallType = type == t.id ? null : t.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (filter.activeCount > 0 || filter.sort != EntrySort.category)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(side, 4, side, 4),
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
                          _mem.wallQuery.trim().isNotEmpty || filter.activeCount > 0 || type != null
                              ? tr('Keine Einträge gefunden.')
                              : tr('Noch keine Ideen hier. Lege mit „Neue Idee“ die erste an.'),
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
                        padding: EdgeInsets.fromLTRB(side, i == 0 ? 8 : 20, side, 0),
                        sliver: SliverToBoxAdapter(child: _groupHeading(context, g)),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(side, 8, side, i == groups.length - 1 ? 96 : 0),
                      sliver: EntryRows(
                        entries: g.entries,
                        maxWidth: narrow ? 220 : 280,
                        cardOf: (e) => FileTarget(
                          key: ValueKey(e.id),
                          onFiles: (x, _) => addIncoming(context, e, x),
                          radius: 16,
                          child: WallCard(
                            entry: e,
                            draggable: filter.sort.draggable,
                            selecting: _picked.isNotEmpty,
                            picked: _picked.contains(e.id),
                            onTap: () => _tap(e),
                            onMenu: (at) => _menu(e, at),
                          ),
                        ),
                      ),
                    ),
                  ],
              ],
            ),
          ),
          if (_picked.isNotEmpty) Positioned(left: 8, right: 8, bottom: 16, child: Center(child: _pickBar(p, narrow))),
        ],
      ),
    );
    return FileTarget(
      onFiles: (x, _) => _newEntry(x),
      hint: (_) => tr('Neue Idee anlegen'),
      paste: true,
      child: page,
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

  /// Handy: Titel mit Welt-Menü (Welt wechseln, neue Welt, überall suchen).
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
        } else if (v == 'search') {
          widget.onSearch?.call();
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
        if (widget.onSearch != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(value: 'search', child: ListTile(leading: const Icon(Icons.search), title: Text(tr('Überall suchen')))),
        ],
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

/// Öffnet eine Idee. Ist schon eine offen, geht es in deren Verlauf weiter (nicht darüber),
/// sonst führt „Zurück“ dorthin, wo sie geöffnet wurde.
Future<void> openEntry(BuildContext context, Entry e, {bool isNew = false}) async {
  final store = AppScope.of(context);
  final trail = IdeaTrail.top(editor: true);
  if (trail != null) {
    trail.open(e.id);
    return;
  }
  final reader = IdeaTrail.top(editor: false);
  final from = reader != null ? store.entry(reader.current)?.title : (ModalRoute.of(context)?.isFirst ?? false ? placeName?.call() : null);
  final opened = {e.id};
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => IdeaTrail(
      first: e.id,
      from: from,
      opened: opened,
      editor: true,
      builder: (_, id, trail) => EntryPage(entryId: id, isNew: isNew && id == e.id, trail: trail),
    ),
  ));
  // Leere neue Einträge nicht aufheben
  for (final id in opened) {
    final cur = store.entry(id);
    if (cur != null && store.isDisposable(cur)) await store.deleteEntry(cur);
  }
}

String relativeDate(DateTime d) {
  final now = DateTime.now();
  final diff = daysBetween(d, now);
  if (diff == 0) return tr('Heute');
  if (diff == 1) return tr('Gestern');
  if (d.year == now.year) return DateFormat(tr('d. MMM')).format(d);
  return DateFormat(tr('d. MMM yyyy')).format(d);
}

/// Vorschaubild, das in beiden Richtungen höchstens [max] Pixel groß geladen wird.
/// Nur die Breite zu begrenzen reicht nicht: ein sehr langes Bild (z. B. Bildschirmfoto einer
/// ganzen Webseite) wird sonst zehntausende Pixel hoch, was auf manchen Handys die Grafik
/// überfordert (ganzer Bildschirm schwarz).
ImageProvider thumbnailImage(String path, int max) =>
    ResizeImage(FileImage(File(path)), width: max, height: max, policy: ResizeImagePolicy.fit);

/// Farbfilter für Erledigtes: nimmt die Farben heraus.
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
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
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
