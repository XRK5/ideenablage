import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../category_merge.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'board.dart';
import 'calendar.dart';
import 'done_page.dart';
import 'data_actions.dart';
import 'lexicon.dart';
import 'nav.dart';
import 'pan_zoom.dart';
import 'quick_search.dart';
import 'relations.dart';
import 'settings_page.dart';
import 'storyboard.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import 'view_memory.dart';
import 'worlds_ui.dart';
import '../i18n.dart';
import '../worldbuilding.dart';
import 'world_maps.dart';
import 'world_timeline.dart';

/// Bereiche der App.
enum Section { board, calendar, storyboard, done, settings, lexicon, relations, timeline, maps }

/// Handy-Leiste unten, zugleich Strg+1 bis 5. Einstellungen stehen am Handy oben (Zahnrad).
const _mainSections = [Section.board, Section.calendar, Section.storyboard, Section.lexicon, Section.done];

/// Liegen im Storyboard, mit Zurück-Knopf.
const _worldViews = {Section.relations, Section.timeline, Section.maps};

/// Zahnrad oben rechts (nur mit der Handy-Leiste, am PC stehen die Einstellungen in der Seitenleiste).
class SettingsGear extends StatelessWidget {
  const SettingsGear({super.key});

  @override
  Widget build(BuildContext context) {
    final shell = context.findAncestorStateOfType<_ShellState>();
    if (shell == null || MediaQuery.sizeOf(context).width >= 860) return const SizedBox.shrink();
    return IconButton(
      tooltip: tr('Einstellungen'),
      onPressed: () => shell._goSection(Section.settings),
      icon: const Icon(Icons.settings_outlined),
    );
  }
}

/// Grundgerüst: Seitenleiste am PC, untere Navigationsleiste am Handy.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  /// Storyboard am Handy im Vollbild.
  bool _storyFull = false;

  Section section = Section.board;
  String? categoryId; // null = alle Ideen
  String? boardId; // gewähltes Storyboard
  String? _mapId;

  // ---- Zurück und Vorwärts ----
  // Jeder Wechsel von Bereich, Kategorie, Storyboard oder Landkarte ist ein Schritt.
  final List<Place> _past = [], _future = [];
  DateTime _lastBack = DateTime(2000);

  /// Welt des gezeigten Ortes (der Wechsel der Welt steht schon im Store, bevor hier der Ort wechselt).
  late String _worldId;
  late AppStore _store;

  Place get _place => Place(section, categoryId: categoryId, boardId: boardId, mapId: _mapId, worldId: _worldId);

  void _go(VoidCallback change) {
    final from = _place;
    setState(change);
    _worldId = _store.currentWorldId;
    if (_place == from) return;
    // Hin und her zwischen zwei Orten füllt den Verlauf nicht.
    _past
      ..remove(from)
      ..add(from);
    if (_past.length > 30) _past.removeAt(0);
    _future.clear();
  }

  void _goSection(Section s) => _go(() => section = s);

  /// Vom Abgleich-Knopf aus: gleich zu Dropbox.
  void _syncSettings() {
    ViewMemory.of(_store).settings = SettingsGroup.data;
    _goSection(Section.settings);
  }

  /// Letzter Ort aus [from], den es noch gibt; der jetzige kommt nach [to].
  bool _step(List<Place> from, List<Place> to) {
    final now = _place;
    while (from.isNotEmpty) {
      final p = from.removeLast();
      if (p == now || !p.exists(_store)) continue;
      to.add(now);
      setState(() {
        section = p.section;
        if (p.section == Section.board) categoryId = p.id;
        if (p.section == Section.storyboard) boardId = p.id;
        if (p.section == Section.maps) _mapId = p.id;
      });
      if (p.worldId != null && p.worldId != _store.currentWorldId) _store.currentWorldId = p.worldId!;
      _worldId = _store.currentWorldId;
      return true;
    }
    return false;
  }

  /// Zurück: erst innerhalb der Ansicht, dann zum vorigen Ort. Auf der obersten Ebene beendet am Handy
  /// erst der zweite Druck die App.
  void _back() {
    if (pageBack?.call() ?? false) return;
    if (_step(_past, _future)) return;
    if (_worldViews.contains(section)) {
      setState(() => section = Section.storyboard);
      return;
    }
    if (section != Section.board || categoryId != null) {
      setState(() {
        section = Section.board;
        categoryId = null;
      });
      return;
    }
    if (!Platform.isAndroid) return;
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

  /// Name des gezeigten Ortes, für „Zurück: …“ in einer Idee.
  String _placeName() => switch (section) {
    Section.board => (categoryId == null ? null : _store.category(categoryId!)?.name) ?? tr('Pinnwand'),
    Section.calendar => tr('Kalender'),
    Section.storyboard => (boardId == null ? null : _store.board(boardId!)?.name) ?? tr('Storyboard'),
    Section.done => tr('Erledigt'),
    Section.settings => tr('Einstellungen'),
    Section.lexicon => tr('Lexikon'),
    Section.relations => tr('Beziehungsnetz'),
    Section.timeline => tr('Welt-Zeitleiste'),
    Section.maps => _store.map(_mapId)?.name ?? tr('Landkarten'),
  };

  // ---- Tasten und Maustasten, überall in der App ----

  Route<dynamic>? get _top {
    Route<dynamic>? top;
    Navigator.of(context).popUntil((r) {
      top = r;
      return true;
    });
    return top;
  }

  /// Zurück bzw. Vorwärts über Alt+Pfeil und die Maustasten am Daumen.
  void _leave(bool forward) {
    final top = _top;
    if (top is PopupRoute) {
      // Fenster: Zurück schließt es, wenn auch ein Klick daneben es schließen würde.
      if (!forward && top.barrierDismissible) Navigator.of(context).maybePop();
    } else if (!forward) {
      Navigator.of(context).maybePop();
    } else if (top?.isFirst ?? true) {
      _step(_future, _past);
    } else {
      (IdeaTrail.top(editor: true) ?? IdeaTrail.top(editor: false))?.forward();
    }
  }

  void _onPointer(PointerEvent e) {
    if (e is! PointerDownEvent || !mounted) return;
    if (e.buttons & kBackMouseButton != 0) _leave(false);
    if (e.buttons & kForwardMouseButton != 0) _leave(true);
  }

  static bool get _ctrl => HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;

  /// Vor allen anderen: Alt+Pfeil geht auch aus einem Textfeld heraus zurück, Esc verlässt erst das Textfeld.
  KeyEventResult _onKeyFirst(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || _ctrl) return KeyEventResult.ignored;
    final key = e.logicalKey, alt = HardwareKeyboard.instance.isAltPressed;
    if (alt && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight)) {
      _leave(key == LogicalKeyboardKey.arrowRight);
    } else if (!alt && key == LogicalKeyboardKey.escape && typingInField() && _top is! PopupRoute) {
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Nur Tasten, die sonst niemand gebraucht hat (Textfeld, Storyboard … gehen vor).
  KeyEventResult _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    final ctrl = _ctrl;
    final key = e.logicalKey;
    final top = _top;
    if (top is PopupRoute || kb.isAltPressed) return KeyEventResult.ignored;
    final inShell = top?.isFirst ?? true;
    if (key == LogicalKeyboardKey.escape && !ctrl) {
      if (inShell && section == Section.storyboard) {
        // Auf dem Board bricht Esc nur ab (Verbinden, Auswahl), es verlässt das Board nicht.
        return KeyEventResult.ignored;
      } else {
        Navigator.of(context).maybePop();
      }
      return KeyEventResult.handled;
    }
    if (!ctrl || kb.isShiftPressed) return KeyEventResult.ignored;
    final digit = const [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ].indexOf(key);
    if (digit >= 0) {
      _home();
      _goSection(_mainSections[digit]);
    } else if (key == LogicalKeyboardKey.keyK) {
      _search();
    } else if (key == LogicalKeyboardKey.keyF) {
      inShell && pageFind != null ? pageFind!() : _search();
    } else if (key == LogicalKeyboardKey.keyN) {
      _newIdea();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Offene Ideen schließen.
  void _home() => Navigator.of(context).popUntil((r) => r.isFirst);

  Future<void> _newIdea() async {
    final cat = section == Section.board && categoryId != null && _store.category(categoryId!) != null
        ? categoryId!
        : await _store.newIdeaCategoryIn(_store.currentWorldId);
    final e = await _store.createEntry(cat);
    if (!mounted) return;
    _home();
    await openEntry(context, e, isNew: true);
  }

  Future<void> _search() async {
    final hit = await showQuickSearch(context);
    if (hit == null || !mounted) return;
    if (hit.entry != null) {
      await openEntry(context, hit.entry!);
      return;
    }
    _home();
    if (hit.worldId case final w? when w != _store.currentWorldId) _store.currentWorldId = w;
    if (hit.day != null) {
      calendarRequest.value = hit.day;
      return;
    }
    _go(() {
      section = hit.section;
      switch (section) {
        case Section.board:
          categoryId = hit.id;
        case Section.storyboard:
          boardId = hit.id ?? boardId;
        case Section.maps:
          _mapId = hit.id ?? _mapId;
        default:
      }
    });
  }

  @override
  void initState() {
    super.initState();
    storyboardRequest.addListener(_onBoardRequest);
    mapRequest.addListener(_onMapRequest);
    calendarRequest.addListener(_onCalendarRequest);
    FocusManager.instance
      ..addEarlyKeyEventHandler(_onKeyFirst)
      ..addLateKeyEventHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    placeName = _placeName;
  }

  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _store = context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
    _worldId = _store.currentWorldId;
    _store.addListener(_onStore);
  }

  /// Welt anderswo gewechselt (Welt-Menü): gilt ab jetzt für diesen Ort. Erst nach dem laufenden Schritt,
  /// denn meist folgt darin gleich der Wechsel des Ortes, und Zurück soll noch in die alte Welt führen.
  void _onStore() => scheduleMicrotask(() {
    if (mounted) _worldId = _store.currentWorldId;
  });

  void _onCalendarRequest() {
    if (calendarRequest.value == null) return;
    // Kalender neu aufbauen, damit er den gewünschten Tag übernimmt.
    _go(() {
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
    FocusManager.instance
      ..removeEarlyKeyEventHandler(_onKeyFirst)
      ..removeLateKeyEventHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    if (placeName == _placeName) placeName = null;
    _store.removeListener(_onStore);
    super.dispose();
  }

  void _onBoardRequest() {
    final id = storyboardRequest.value;
    if (id == null) return;
    storyboardRequest.value = null;
    _pickBoard(id);
  }

  void _onMapRequest() {
    final id = mapRequest.value;
    if (id == null) return;
    mapRequest.value = null;
    final m = _store.map(id);
    if (m == null) return;
    if (_store.world(m.worldId) != null && _store.currentWorldId != m.worldId) _store.currentWorldId = m.worldId;
    _go(() {
      _mapId = id;
      section = Section.maps;
    });
  }

  void _pickBoard(String? id) => _go(() {
        boardId = id;
        section = Section.storyboard;
      });

  void _pickCategory(String? id) => _go(() {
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
          openSettings: _syncSettings,
          onSearch: _search,
        ),
      Section.calendar => CalendarPage(key: _calendarKey),
      Section.storyboard => StoryboardPage(
          boardId: boardId,
          onBoard: _pickBoard,
          onSection: _goSection,
          fullscreen: _storyFull && !wide,
          onFullscreen: wide ? null : (v) => setState(() => _storyFull = v),
        ),
      Section.done => const DonePage(),
      Section.settings => SettingsPage(onBack: wide ? null : _back),
      Section.lexicon => const LexiconPage(),
      Section.relations => RelationsPage(onBack: _back),
      Section.timeline => WorldTimelinePage(onBack: _back),
      Section.maps => WorldMapsPage(
          mapId: _mapId,
          onMap: (id, {required step}) => step ? _go(() => _mapId = id) : _mapId = id,
          backTo: switch (_past.lastOrNull) {
            Place(section: Section.maps, :final id) => _store.map(id)?.name,
            _ => null,
          },
          onBack: _back,
        ),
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
                onSection: _goSection,
                onCategory: _pickCategory,
                onBoard: _pickBoard,
                onSearch: _search,
                openSync: _syncSettings,
              ),
            ),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }
    // Einstellungen haben keinen eigenen Platz in der Leiste: der Bereich, aus dem man kam, bleibt markiert.
    final shown = _worldViews.contains(section)
        ? Section.storyboard
        : section == Section.settings
            ? _past.reversed.map((p) => _worldViews.contains(p.section) ? Section.storyboard : p.section).firstWhere(_mainSections.contains, orElse: () => Section.board)
            : section;
    return Scaffold(
      body: SafeArea(child: body),
      // Storyboard-Vollbild: ohne App-Leiste unten.
      bottomNavigationBar: section == Section.storyboard && _storyFull ? null : NavigationBarTheme(
        data: NavigationBarTheme.of(context).copyWith(
            labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 11, fontWeight: FontWeight.w500))),
        child: NavigationBar(
        selectedIndex: _mainSections.indexOf(shown),
        onDestinationSelected: (i) => _goSection(_mainSections[i]),
        destinations: [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: tr('Pinnwand')),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: tr('Kalender')),
          NavigationDestination(icon: Icon(Icons.account_tree_outlined), selectedIcon: Icon(Icons.account_tree), label: tr('Storyboard')),
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: tr('Lexikon')),
          NavigationDestination(icon: Icon(Icons.task_alt_outlined), selectedIcon: Icon(Icons.task_alt), label: tr('Erledigt')),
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
    required this.onSearch,
    required this.openSync,
  });
  final Section section;
  final String? categoryId;
  final String? boardId;
  final ValueChanged<Section> onSection;
  final ValueChanged<String?> onCategory;
  final ValueChanged<String?> onBoard;
  final VoidCallback onSearch, openSync;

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

    // Die Welten in der Mitte gehen bis an den Rand, alles andere hat links und rechts Abstand.
    Widget block(List<Widget> children) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        );

    return Container(
      decoration: BoxDecoration(color: p.card, border: Border(right: BorderSide(color: p.line))),
      padding: const EdgeInsets.only(top: 24, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          block([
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
            _NavTile(icon: Icons.search, label: tr('Suchen'), selected: false, onTap: widget.onSearch, trailing: tr('Strg+K')),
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
          ]),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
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
          block([
            const SizedBox(height: 12),
            SyncCard(openSettings: widget.openSync),
            _NavTile(
              icon: Icons.settings_outlined,
              label: tr('Einstellungen'),
              selected: section == Section.settings,
              onTap: () => widget.onSection(Section.settings),
            ),
          ]),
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
