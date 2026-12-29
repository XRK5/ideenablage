import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../search.dart';
import '../store.dart';
import 'shell.dart';
import 'theme.dart';
import 'worlds_ui.dart';

/// Bereiche, die die Schnellsuche kennt.
Map<Section, (String, IconData)> get _sections => {
  Section.board: (tr('Pinnwand'), Icons.dashboard_outlined),
  Section.calendar: (tr('Kalender'), Icons.calendar_month_outlined),
  Section.storyboard: (tr('Storyboard'), Icons.account_tree_outlined),
  Section.lexicon: (tr('Lexikon'), Icons.menu_book_outlined),
  Section.relations: (tr('Beziehungsnetz'), Icons.hub_outlined),
  Section.timeline: (tr('Welt-Zeitleiste'), Icons.timeline_outlined),
  Section.maps: (tr('Landkarten'), Icons.map_outlined),
  Section.done: (tr('Erledigt'), Icons.task_alt_outlined),
  Section.settings: (tr('Einstellungen'), Icons.settings_outlined),
};

/// Schnellsuche (Strg+K) über alle Welten. Gibt den gewählten Treffer zurück.
Future<SearchHit?> showQuickSearch(BuildContext context) =>
    showDialog<SearchHit>(context: context, builder: (_) => const _QuickSearch());

extension SearchHitTarget on SearchHit {
  /// Bereich, in dem der Treffer liegt.
  Section get section => switch (kind) {
    HitKind.section => Section.values.byName(id!),
    HitKind.board => Section.storyboard,
    HitKind.map => Section.maps,
    HitKind.event => Section.calendar,
    HitKind.entry || HitKind.category || HitKind.world => Section.board,
  };
}

class _QuickSearch extends StatefulWidget {
  const _QuickSearch();

  @override
  State<_QuickSearch> createState() => _QuickSearchState();
}

class _QuickSearchState extends State<_QuickSearch> {
  static const _max = 60, _rowH = 52.0;
  final _scroll = ScrollController();
  String _query = '';
  int _at = 0;
  List<SearchHit> _hits = const [];

  void _search(AppStore store) => _hits = searchEverything(
    store,
    _query,
    sections: {for (final s in _sections.entries) s.key.name: s.value.$1},
  ).take(_max).toList();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _search(AppScope.of(context));
    if (_at >= _hits.length) _at = 0;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _move(int by) {
    if (_hits.isEmpty) return;
    setState(() => _at = (_at + by) % _hits.length);
    if (!_scroll.hasClients) return;
    final top = _at * _rowH, pos = _scroll.position;
    if (top < pos.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _rowH > pos.pixels + pos.viewportDimension) {
      _scroll.jumpTo((top + _rowH - pos.viewportDimension).clamp(0, pos.maxScrollExtent));
    }
  }

  void _pick() {
    if (_at < _hits.length) Navigator.pop(context, _hits[_at]);
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _move(1);
      case LogicalKeyboardKey.arrowUp:
        _move(-1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final screen = MediaQuery.sizeOf(context);
    final narrow = screen.width < 600;
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(narrow ? 12 : 40, narrow ? 12 : 72, narrow ? 12 : 40, 12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 600, maxHeight: screen.height * .7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Focus(
                onKeyEvent: _key,
                child: TextField(
                  autofocus: true,
                  textInputAction: TextInputAction.go,
                  onChanged: (v) => setState(() {
                    _query = v;
                    _at = 0;
                    _search(AppScope.of(context));
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                  }),
                  onSubmitted: (_) => _pick(),
                  decoration: InputDecoration(
                    hintText: tr('Überall suchen …'),
                    prefixIcon: const Icon(Icons.search, size: 20),
                  ),
                ),
              ),
            ),
            if (_query.trim().isEmpty && _hits.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Text(tr('Zuletzt bearbeitet'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.muted)),
              ),
            if (_hits.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                child: Text(tr('Nichts gefunden.'), style: TextStyle(color: p.muted)),
              )
            else
              Flexible(
                child: ListView.builder(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemExtent: _rowH,
                  itemCount: _hits.length,
                  itemBuilder: (_, i) => _row(p, _hits[i], i),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(Palette p, SearchHit h, int i) {
    final e = h.entry;
    Widget icon(IconData d, [Color? c]) => SizedBox(width: 28, child: Icon(d, size: 20, color: c ?? p.muted));
    final lead = switch (h.kind) {
      HitKind.entry => EntryAvatar(entry: e!, size: 28),
      HitKind.section => icon(_sections[h.section]!.$2),
      HitKind.board => icon(Icons.account_tree_outlined),
      HitKind.map => icon(Icons.map_outlined),
      HitKind.world => icon(Icons.public),
      HitKind.category => icon(Icons.label_outline, p.category(h.color!)),
      HitKind.event => icon(Icons.event, h.color == null ? p.kind(DayItemKind.event) : p.category(h.color!)),
    };
    return Material(
      color: i == _at ? p.hover : Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.pop(context, h),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      h.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
                    ),
                    if (h.sub.isNotEmpty)
                      Text(h.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
                  ],
                ),
              ),
              if (h.day != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text(DateFormat(tr('d. MMM yyyy')).format(h.day!), style: TextStyle(fontSize: 12, color: p.muted)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
