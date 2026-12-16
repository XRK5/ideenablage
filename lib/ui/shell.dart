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
import 'settings_page.dart';
import 'storyboard.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import '../i18n.dart';

enum Section { board, calendar, storyboard, done, settings }

/// Grundgerüst: Seitenleiste am PC, untere Navigationsleiste am Handy.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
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
  String? categoryId; // null = alle Ideen
  String? boardId; // gewähltes Storyboard

  @override
  void initState() {
    super.initState();
    storyboardRequest.addListener(_onBoardRequest);
    calendarRequest.addListener(_onCalendarRequest);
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
    calendarRequest.removeListener(_onCalendarRequest);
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
          showCategoryChips: !wide,
          openSettings: () => setState(() => section = Section.settings),
        ),
      Section.calendar => CalendarPage(key: _calendarKey),
      Section.storyboard => StoryboardPage(boardId: boardId, onBoard: (id) => setState(() => boardId = id)),
      Section.done => const DonePage(),
      Section.settings => const SettingsPage(),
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
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarTheme.of(context).copyWith(
            labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 11, fontWeight: FontWeight.w500))),
        child: NavigationBar(
        selectedIndex: section.index,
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

class _Sidebar extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final entries = store.entries;
    final dark = Theme.of(context).brightness == Brightness.dark;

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
            selected: section == Section.board && categoryId == null,
            onTap: () => onCategory(null),
            trailing: '${entries.length}',
          ),
          _NavTile(
            icon: Icons.calendar_month_outlined,
            label: tr('Kalender'),
            selected: section == Section.calendar,
            onTap: () => onSection(Section.calendar),
          ),
          _NavTile(
            icon: Icons.account_tree_outlined,
            label: tr('Storyboard'),
            selected: section == Section.storyboard,
            onTap: () => onBoard(boardId),
            trailing: '${store.boards.length}',
          ),
          _NavTile(
            icon: Icons.task_alt_outlined,
            label: tr('Erledigt'),
            selected: section == Section.done,
            onTap: () => onSection(Section.done),
            trailing: '${store.doneItems.length}',
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Text(tr('Kategorien').toUpperCase(),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: .8, color: p.muted)),
          ),
          Expanded(
            // Kategorien: gedrückt halten und ziehen ändert die Reihenfolge (Handy und PC).
            child: ReorderableListView(
              buildDefaultDragHandles: false,
              onReorderItem: (from, to) {
                final list = [...store.categories];
                final moved = list.removeAt(from);
                list.insert(to, moved);
                store.reorderCategories([for (final c in list) c.id]);
              },
              footer: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: p.muted,
                      minimumSize: const Size(44, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () async {
                      final c = await showCategoryDialog(context);
                      if (c != null) onCategory(c.id);
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(tr('Neue Kategorie')),
                  ),
                ),
              ),
              children: [
                for (final (i, c) in store.categories.indexed)
                  ReorderableDelayedDragStartListener(
                    key: ValueKey(c.id),
                    index: i,
                    child: _NavTile(
                      dot: p.category(c.color),
                      label: c.name,
                      selected: section == Section.board && categoryId == c.id,
                      onTap: () => onCategory(c.id),
                      onEdit: () => showCategoryDialog(context, existing: c),
                      // Langes Drücken verschiebt (bearbeiten über „…“ oder Rechtsklick).
                      editOnLongPress: false,
                      trailing: '${entries.where((e) => e.categoryId == c.id).length}',
                    ),
                  ),
              ],
            ),
          ),
          SyncCard(openSettings: () => onSection(Section.settings)),
          _NavTile(
            icon: Icons.settings_outlined,
            label: tr('Einstellungen'),
            selected: section == Section.settings,
            onTap: () => onSection(Section.settings),
          ),
        ],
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
  });
  final bool editOnLongPress;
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
                    Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, borderRadius: BorderRadius.circular(3))),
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
  String? nameError;

  return showDialog<IdeaCategory>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        Future<void> save() async {
          final n = name.text.trim();
          if (n.isEmpty) return;
          final taken = store.categories.any((c) =>
              c.id != existing?.id && normalizeCategoryName(c.name) == normalizeCategoryName(n));
          if (taken && existing != null) {
            setState(() => nameError = tr('Diesen Namen gibt es schon.'));
            return;
          }
          if (existing != null) {
            existing.name = n;
            existing.color = color;
            await store.saveCategory(existing);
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
            if (existing != null && store.categories.length > 1)
              TextButton(
                onPressed: () async {
                  final others = store.categories.where((c) => c.id != existing.id).toList();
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
