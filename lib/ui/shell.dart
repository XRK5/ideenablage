import 'data_actions.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../category_merge.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'board.dart';
import 'calendar.dart';
import 'done_page.dart';
import 'lexicon.dart';
import 'relations.dart';
import 'settings_page.dart';
import 'storyboard.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import 'worlds_ui.dart';
import '../i18n.dart';
import '../worldbuilding.dart';
import 'world_maps.dart';
import 'world_timeline.dart';

/// Bereiche der App. Lexikon und Beziehungsnetz (ab 1.20.0) stehen hinten, damit die
/// Handy-Leiste (erste fünf) gleich bleibt.
enum Section { board, calendar, storyboard, done, settings, lexicon, relations, timeline, maps }

/// Grundgerüst: Seitenleiste am PC, untere Navigationsleiste am Handy.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  /// Storyboard am Handy im Vollbild.
  bool _storyFull = false;

  Section _section = Section.board;
  Section get section => _section;

  /// Wechsel zwischen den Bereichen merken, damit die Zurück-Taste dorthin zurückführt.
  set section(Section s) {
    if (s == _section) return;
    _history.remove(s);
    _history.add(_section);
    _section = s;
  }

  final List<Section> _history = [];
  DateTime _lastBack = DateTime(2000);

  /// Zurück-Taste (Android): erst innerhalb der App zurück, auf der obersten Ebene erst beim zweiten Druck beenden.
  void _back() {
    if (section == Section.storyboard && (storyboardBackHandler?.call() ?? false)) return;
    if (_history.isNotEmpty) {
      setState(() => _section = _history.removeLast());
      return;
    }
    if (section != Section.board || categoryId != null) {
      setState(() {
        _section = Section.board;
        categoryId = null;
      });
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastBack) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Nochmal zurück zum Beenden')), duration: Duration(seconds: 2)));
  }
  static const _worldViews = {Section.relations, Section.timeline, Section.maps};

  /// Beziehungsnetz, Welt-Zeitleiste und Landkarten verlassen: dorthin zurück, woher man kam
  /// (meist das Storyboard), sonst ins Storyboard.
  void _leaveWorldView() => setState(() {
        _section = _history.isNotEmpty ? _history.removeLast() : Section.storyboard;
      });

  /// Esc in Beziehungsnetz, Welt-Zeitleiste und Landkarten = zurück (nicht, solange ein Dialog offen ist).
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return false;
    if (!mounted || !_worldViews.contains(section)) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    // Beim Tippen in ein Textfeld gehört Esc dem Textfeld.
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && (focus.widget is EditableText || focus.findAncestorStateOfType<EditableTextState>() != null)) return false;
    _leaveWorldView();
    return true;
  }

  String? categoryId; // null = alle Ideen
  String? boardId; // gewähltes Storyboard

  @override
  void initState() {
    super.initState();
    storyboardRequest.addListener(_onBoardRequest);
    mapRequest.addListener(_onMapRequest);
    calendarRequest.addListener(_onCalendarRequest);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _onCalendarRequest() {
    if (calendarRequest.value == null) return;
    // Kalender neu aufbauen, damit er den gewünschten Tag übernimmt.
    setState(() {
      section = Section.calendar;
      _calendarKey = UniqueKey();
    });
  }

  Key _calendarKey = UniqueKey();

  @override
  void dispose() {
    storyboardRequest.removeListener(_onBoardRequest);
    mapRequest.removeListener(_onMapRequest);
    calendarRequest.removeListener(_onCalendarRequest);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _onBoardRequest() {
    final id = storyboardRequest.value;
    if (id == null) return;
    storyboardRequest.value = null;
    setState(() {
      boardId = id;
      section = Section.storyboard;
    });
  }

  String? _mapId;

  void _onMapRequest() {
    final id = mapRequest.value;
    if (id == null) return;
    mapRequest.value = null;
    final store = AppScope.of(context);
    final m = store.map(id);
    if (m == null) return;
    if (store.world(m.worldId) != null) store.currentWorldId = m.worldId;
    setState(() {
      _mapId = id;
      section = Section.maps;
    });
  }

  void _pickBoard(String? id) => setState(() {
        boardId = id;
        section = Section.storyboard;
      });

  void _pickCategory(String? id) => setState(() {
        categoryId = id;
        section = Section.board;
      });

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: _build(context),
      );

  Widget _build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 860;
    final body = switch (section) {
      Section.board => BoardPage(
          categoryId: categoryId,
          onCategory: _pickCategory,
          onSection: (s) => setState(() => section = s),
          showCategoryChips: !wide,
          openSettings: () => setState(() => section = Section.settings),
        ),
      Section.calendar => CalendarPage(key: _calendarKey),
      Section.storyboard => StoryboardPage(
          boardId: boardId,
          onBoard: (id) => setState(() => boardId = id),
          onSection: (s) => setState(() => section = s),
          fullscreen: _storyFull && !wide,
          onFullscreen: wide ? null : (v) => setState(() => _storyFull = v),
        ),
      Section.done => const DonePage(),
      Section.settings => const SettingsPage(),
      Section.lexicon => const LexiconPage(),
      Section.relations => RelationsPage(onBack: _leaveWorldView),
      Section.timeline => WorldTimelinePage(onBack: _leaveWorldView),
      Section.maps => WorldMapsPage(mapId: _mapId, onBack: _leaveWorldView),
    };

    if (wide) {
      return Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 248,
              child: _Sidebar(
                section: section,
                categoryId: categoryId,
                boardId: boardId,
                onSection: (s) => setState(() => section = s),
                onCategory: _pickCategory,
                onBoard: _pickBoard,
              ),
            ),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }
    return Scaffold(
      body: SafeArea(child: body),
      // Storyboard-Vollbild: ohne App-Leiste unten.
      bottomNavigationBar: section == Section.storyboard && _storyFull ? null : NavigationBarTheme(
        data: NavigationBarTheme.of(context).copyWith(
            labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 11, fontWeight: FontWeight.w500))),
        child: NavigationBar(
        selectedIndex: section.index < 5 ? section.index : (_worldViews.contains(section) ? Section.storyboard.index : 0),
        onDestinationSelected: (i) => setState(() => section = Section.values[i]),
        destinations: [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: tr('Pinnwand')),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: tr('Kalender')),
          NavigationDestination(icon: Icon(Icons.account_tree_outlined), selectedIcon: Icon(Icons.account_tree), label: tr('Storyboard')),
          NavigationDestination(icon: Icon(Icons.task_alt_outlined), selectedIcon: Icon(Icons.task_alt), label: tr('Erledigt')),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: tr('Einstellungen')),
        ],
        ),
      ),
    );
  }
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.section,
    required this.categoryId,
    required this.boardId,
    required this.onSection,
    required this.onCategory,
    required this.onBoard,
  });
  final Section section;
  final String? categoryId;
  final String? boardId;
  final ValueChanged<Section> onSection;
  final ValueChanged<String?> onCategory;
  final ValueChanged<String?> onBoard;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  /// Aufgeklappte Welten (die gewählte ist immer offen, außer man klappt sie zu).
  final Set<String> _open = {};
  final Set<String> _closed = {};

  bool _isOpen(AppStore store, String id) =>
      _open.contains(id) || (id == store.currentWorldId && !_closed.contains(id));

  void _toggle(AppStore store, String id) => setState(() {
        if (_isOpen(store, id)) {
          _open.remove(id);
          _closed.add(id);
        } else {
          _closed.remove(id);
          _open.add(id);
        }
      });

  void _selectWorld(AppStore store, String id, {String? categoryId}) {
    if (store.currentWorldId != id) store.currentWorldId = id;
    _closed.remove(id);
    widget.onCategory(categoryId);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final section = widget.section;
    final worldEntries = store.worldEntries();
    final all = store.entries;
    final typed = worldEntries.where((e) => store.typeOf(e) != null).length;

    return Container(
      decoration: BoxDecoration(color: p.card, border: Border(right: BorderSide(color: p.line))),
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(9)),
                child: const Icon(Icons.lightbulb_outline, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(tr('Ideenablage'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: p.ink)),
              ),
              IconButton(
                tooltip: dark ? tr('Hellen Modus einschalten') : tr('Dunklen Modus einschalten'),
                onPressed: () => store.themeMode = dark ? ThemeModeSetting.light : ThemeModeSetting.dark,
                icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _NavTile(
            icon: Icons.dashboard_outlined,
            label: tr('Pinnwand'),
            selected: section == Section.board && widget.categoryId == null,
            onTap: () => widget.onCategory(null),
            trailing: '${worldEntries.length}',
          ),
          _NavTile(
            icon: Icons.calendar_month_outlined,
            label: tr('Kalender'),
            selected: section == Section.calendar,
            onTap: () => widget.onSection(Section.calendar),
          ),
          _NavTile(
            icon: Icons.account_tree_outlined,
            label: tr('Storyboard'),
            // Beziehungsnetz, Welt-Zeitleiste und Landkarten liegen im Storyboard.
            selected: section == Section.storyboard ||
                section == Section.relations ||
                section == Section.timeline ||
                section == Section.maps,
            onTap: () => widget.onBoard(widget.boardId),
            trailing: '${store.boards.length}',
          ),
          _NavTile(
            icon: Icons.menu_book_outlined,
            label: tr('Lexikon'),
            selected: section == Section.lexicon,
            onTap: () => widget.onSection(Section.lexicon),
            trailing: typed == 0 ? null : '$typed',
          ),
          _NavTile(
            icon: Icons.task_alt_outlined,
            label: tr('Erledigt'),
            selected: section == Section.done,
            onTap: () => widget.onSection(Section.done),
            trailing: '${store.doneItems.length}',
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: -16),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              decoration: BoxDecoration(
                color: p.ground.withValues(alpha: .5),
                border: Border(top: BorderSide(color: p.line), bottom: BorderSide(color: p.line)),
              ),
              child: ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 0, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(tr('Welten'),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted)),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            visualDensity: VisualDensity.compact,
                            foregroundColor: p.accentText,
                            side: BorderSide(color: p.accent.withValues(alpha: .5)),
                            backgroundColor: p.hover,
                          ),
                          onPressed: () async {
                            final w = await showWorldDialog(context);
                            if (w != null) _selectWorld(store, w.id);
                          },
                          icon: const Icon(Icons.add, size: 16),
                          label: Text(tr('Neue Welt'), style: const TextStyle(fontSize: 13)),
                        ),
                      ],
                    ),
                  ),
                  for (final w in store.worlds) ...[
                    _WorldTile(
                      world: w,
                      open: _isOpen(store, w.id),
                      selected: w.id == store.currentWorldId,
                      count: all.where((e) => store.worldOfEntry(e) == w.id).length,
                      onToggle: () => _toggle(store, w.id),
                      onTap: () => _selectWorld(store, w.id),
                      onEdit: () => showWorldDialog(context, existing: w),
                    ),
                    if (_isOpen(store, w.id)) _categories(context, store, w),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SyncCard(openSettings: () => widget.onSection(Section.settings)),
          _NavTile(
            icon: Icons.settings_outlined,
            label: tr('Einstellungen'),
            selected: section == Section.settings,
            onTap: () => widget.onSection(Section.settings),
          ),
        ],
      ),
    );
  }

  /// Kategorien einer Welt (gedrückt halten und ziehen ändert die Reihenfolge).
  Widget _categories(BuildContext context, AppStore store, World w) {
    final p = Palette.of(context);
    final cats = store.categoriesIn(w.id);
    final current = w.id == store.currentWorldId;
    return Padding(
      padding: const EdgeInsets.only(left: 18, bottom: 6),
      child: ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorderItem: (from, to) {
          final list = [...cats];
          final moved = list.removeAt(from);
          list.insert(to, moved);
          store.reorderCategories([for (final c in list) c.id]);
        },
        footer: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: p.muted,
              minimumSize: const Size(44, 36),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: () async {
              if (!current) store.currentWorldId = w.id;
              final c = await showCategoryDialog(context);
              if (c != null) widget.onCategory(c.id);
            },
            icon: const Icon(Icons.add, size: 16),
            label: Text(tr('Neue Kategorie'), style: const TextStyle(fontSize: 13)),
          ),
        ),
        children: [
          for (final (i, c) in cats.indexed)
            ReorderableDelayedDragStartListener(
              key: ValueKey(c.id),
              index: i,
              child: _NavTile(
                dot: p.category(c.color),
                round: true,
                label: c.name,
                selected: current && widget.section == Section.board && widget.categoryId == c.id,
                onTap: () => _selectWorld(store, w.id, categoryId: c.id),
                onEdit: () => showCategoryDialog(context, existing: c),
                editOnLongPress: false,
                trailing: '${store.entries.where((e) => e.categoryId == c.id).length}',
              ),
            ),
        ],
      ),
    );
  }
}

/// Zeile einer Welt: Pfeil zum Auf-/Zuklappen, Farbpunkt, Name, Anzahl Ideen.
class _WorldTile extends StatelessWidget {
  const _WorldTile({
    required this.world,
    required this.open,
    required this.selected,
    required this.count,
    required this.onToggle,
    required this.onTap,
    required this.onEdit,
  });
  final World world;
  final bool open, selected;
  final int count;
  final VoidCallback onToggle, onTap, onEdit;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? p.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onSecondaryTap: onEdit,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                SizedBox(
                  width: 32,
                  child: IconButton(
                    tooltip: open ? tr('Zuklappen') : tr('Aufklappen'),
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    onPressed: onToggle,
                    icon: AnimatedRotation(
                      turns: open ? .25 : 0,
                      duration: const Duration(milliseconds: 150),
                      child: Icon(Icons.chevron_right, color: p.muted),
                    ),
                  ),
                ),
                WorldDot(world: world),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(world.name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: selected ? p.accentText : p.ink)),
                ),
                Text('$count', style: TextStyle(fontSize: 12, color: p.muted)),
                SizedBox(
                  width: 28,
                  child: IconButton(
                    tooltip: tr('Welt bearbeiten'),
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    onPressed: onEdit,
                    icon: Icon(Icons.more_horiz, color: p.muted),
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

class _NavTile extends StatelessWidget {
  const _NavTile({
    this.icon,
    this.dot,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onEdit,
    this.trailing,
    this.editOnLongPress = true,
    this.round = false,
  });
  final bool editOnLongPress;
  final bool round;
  final IconData? icon;
  final Color? dot;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final fg = selected ? p.accentText : p.ink;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? p.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onLongPress: editOnLongPress ? onEdit : null,
          onSecondaryTap: onEdit,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (icon != null) Icon(icon, size: 18, color: fg),
                  if (dot != null)
                    Container(width: round ? 8 : 10, height: round ? 8 : 10, decoration: BoxDecoration(color: dot, borderRadius: BorderRadius.circular(round ? 4 : 3))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: fg)),
                  ),
                  if (trailing != null) Text(trailing!, style: TextStyle(fontSize: 12, color: p.muted)),
                  if (onEdit != null)
                    SizedBox(
                      width: 28,
                      child: IconButton(
                        tooltip: tr('Kategorie bearbeiten'),
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        onPressed: onEdit,
                        icon: Icon(Icons.more_horiz, color: p.muted),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog zum Anlegen oder Bearbeiten einer Kategorie.
Future<IdeaCategory?> showCategoryDialog(BuildContext context, {IdeaCategory? existing}) {
  final store = AppScope.of(context);
  final name = TextEditingController(text: existing?.name ?? '');
  var color = existing?.color ?? categoryColors[store.categories.length % categoryColors.length];
  var worldId = existing == null ? store.currentWorldId : store.categoryWorld(existing);
  String? nameError;

  return showDialog<IdeaCategory>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        Future<void> save() async {
          final n = name.text.trim();
          if (n.isEmpty) return;
          final taken = store.categoriesIn(worldId).any((c) =>
              c.id != existing?.id && normalizeCategoryName(c.name) == normalizeCategoryName(n));
          if (taken && existing != null) {
            setState(() => nameError = tr('Diesen Namen gibt es schon.'));
            return;
          }
          if (existing != null) {
            existing.name = n;
            existing.color = color;
            if (store.categoryWorld(existing) != worldId) {
              await store.moveCategoryToWorld(existing, worldId);
            } else {
              await store.saveCategory(existing);
            }
            if (ctx.mounted) Navigator.pop(ctx, existing);
          } else {
            final c = await store.addCategory(n, color);
            if (ctx.mounted) Navigator.pop(ctx, c);
          }
        }

        return AlertDialog(
          title: Text(existing == null ? tr('Neue Kategorie') : tr('Kategorie bearbeiten')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: InputDecoration(labelText: tr('Name'), errorText: nameError),
                  onSubmitted: (_) => save(),
                ),
                if (existing != null && store.hasSeveralWorlds) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: worldId,
                    decoration: InputDecoration(labelText: tr('Welt')),
                    items: [
                      for (final w in store.worlds)
                        DropdownMenuItem(value: w.id, child: Row(children: [WorldDot(world: w), const SizedBox(width: 8), Text(w.name)])),
                    ],
                    onChanged: (v) => setState(() => worldId = v ?? worldId),
                  ),
                  if (worldId != store.categoryWorld(existing))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(tr('Die Kategorie zieht mit allen Ideen in diese Welt um.'),
                          style: TextStyle(fontSize: 12, color: p.muted)),
                    ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in categoryColors)
                      Semantics(
                        label: tr('Farbe'),
                        selected: c == color,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(22),
                          onTap: () => setState(() => color = c),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: p.category(c),
                              shape: BoxShape.circle,
                              border: Border.all(color: c == color ? p.ink : Colors.transparent, width: 3),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            if (existing != null && store.allCategories.length > 1)
              TextButton(
                onPressed: () async {
                  // Erst Kategorien derselben Welt, sonst irgendeine.
                  final same = store.categoriesIn(store.categoryWorld(existing)).where((c) => c.id != existing.id).toList();
                  final others = same.isNotEmpty ? same : store.allCategories.where((c) => c.id != existing.id).toList();
                  final ok = await showDialog<bool>(
                    context: ctx,
                    builder: (c2) => AlertDialog(
                      title: Text(tr('Kategorie löschen?')),
                      content: Text(tr('Die Einträge werden nach „{0}“ verschoben.', {'0': others.first.name})),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c2, false), child: Text(tr('Abbrechen'))),
                        FilledButton(onPressed: () => Navigator.pop(c2, true), child: Text(tr('Löschen'))),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await store.deleteCategory(existing, others.first);
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: Text(tr('Löschen')),
              ),
            if (existing != null)
              TextButton(
                onPressed: () => exportEntriesFlow(
                    ctx, store.entries.where((e) => e.categoryId == existing.id).toList(), existing.name),
                child: Text(tr('Exportieren')),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: save, child: Text(tr('Speichern'))),
          ],
        );
      },
    ),
  );
}
