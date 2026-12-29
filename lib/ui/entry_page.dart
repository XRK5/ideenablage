import 'data_actions.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../main.dart';
import '../models.dart';
import '../search.dart';
import '../store.dart';
import '../storyboard_model.dart';
import 'board.dart';
import 'calendar.dart';
import 'event_dialog.dart';
import 'entry_actions.dart' show confirmDeleteEntries;
import 'file_drop.dart';
import 'nav.dart';
import 'steckbrief.dart';
import 'storyboard.dart';
import 'world_maps.dart';
import 'worlds_ui.dart';
import '../worldbuilding.dart';
import 'theme.dart';
import '../i18n.dart';

/// Ansicht und Bearbeitung eines Eintrags. Änderungen werden automatisch gespeichert.
class EntryPage extends StatefulWidget {
  const EntryPage({super.key, required this.entryId, this.isNew = false, this.trail});
  final String entryId;
  final bool isNew;

  /// Verlauf, in dem die Idee geöffnet wurde (Zurück, Vorwärts, Schließen).
  final IdeaTrailState? trail;

  @override
  State<EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<EntryPage> {
  late final TextEditingController title;
  late final NameHighlightController text;
  final _textFocus = FocusNode();

  /// Text für Gliederung und erkannte Namen (beim Tippen kurz verzögert aktualisiert).
  String _liveText = '';
  Timer? _liveTimer;

  void _textChanged() {
    if (text.text == _liveText) return;
    _liveTimer?.cancel();
    _liveTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _liveText = text.text);
    });
  }

  void _jumpTo(OutlineItem it) {
    _textFocus.requestFocus();
    text.selection = TextSelection.collapsed(offset: it.offset.clamp(0, text.text.length));
  }

  Future<void> _chooseType(Entry e) async {
    final id = await pickType(context, current: e.typeId);
    if (id == null) return;
    e.typeId = id;
    await store.saveEntry(e);
  }
  Timer? _debounce;
  late AppStore store;
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    store = AppScope.of(context);
    if (!_init) {
      final e = store.entry(widget.entryId)!;
      title = TextEditingController(text: e.title);
      text = NameHighlightController(
        text: e.text,
        color: Palette.of(context).accentText,
        hits: (t) {
          final cur = entry;
          if (cur == null || cur.noAutoNames) return const [];
          return store.nameMatcher(store.worldOfEntry(cur)).find(t, exceptId: cur.id);
        },
      );
      text.addListener(_textChanged);
      _knownTitle = e.title;
      _knownText = e.text;
      _liveText = e.text;
      _init = true;
      store.sync.editorOpened();
    } else {
      _takeOverRemote();
    }
  }

  /// Stand, den dieses Fenster zuletzt gesehen bzw. gespeichert hat.
  String _knownTitle = '', _knownText = '';

  /// Kam per Abgleich eine neuere Fassung vom anderen Gerät, wird sie übernommen, solange hier
  /// nichts getippt wurde. Vorher überschrieb beim Schließen der alte Text die neue Fassung.
  void _takeOverRemote() {
    final e = entry;
    if (e == null) return;
    if (e.title != _knownTitle && title.text == _knownTitle) title.text = e.title;
    if (e.text != _knownText && text.text == _knownText) text.text = e.text;
    _knownTitle = e.title;
    _knownText = e.text;
  }

  Entry? get entry => store.entry(widget.entryId);

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _save);
  }

  Future<void> _save() async {
    final e = entry;
    if (e == null || e.deleted) return;
    // Nur speichern, was hier wirklich getippt wurde.
    if (title.text == _knownTitle && text.text == _knownText) return;
    if (e.title == title.text && e.text == text.text) return;
    e.title = title.text;
    e.text = text.text;
    _knownTitle = e.title;
    _knownText = e.text;
    await store.saveEntry(e);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _liveTimer?.cancel();
    // Erst nach dem letzten Speichern abgleichen lassen.
    _save().whenComplete(store.sync.editorClosed);
    title.dispose();
    text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  Future<void> _addFiles() async {
    final picked = await FilePicker.pickFiles(dialogTitle: tr('Dateien hinzufügen'));
    if (picked.isEmpty || entry == null) return;
    final failed = await store.addFiles(entry!, picked);
    if (failed.isEmpty || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Nicht lesbar: {0}', {'0': failed.join(', ')}))));
  }

  /// Aufs Fenster gezogen oder mit Strg+V eingefügt.
  Future<void> _takeFiles(Incoming x, Offset? _) async {
    final e = entry;
    if (e != null && !e.deleted) await addIncoming(context, e, x);
  }

  Future<void> _pickReminder() async {
    final e = entry!;
    final now = DateTime.now();
    final initial = e.reminderAt ?? DateTime(now.year, now.month, now.day + 1, 18);
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
      helpText: tr('Erinnerung am'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial), helpText: tr('Uhrzeit'));
    if (t == null) return;
    e.reminderAt = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    await store.saveEntry(e);
  }

  Future<void> _delete() async {
    if (!await confirmDeleteEntries(context, 1)) return;
    _debounce?.cancel();
    await store.deleteEntry(entry!);
    if (!mounted) return;
    widget.trail != null ? widget.trail!.leaveDeleted() : Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final e = entry;
    if (e == null) return const Scaffold();
    final cat = store.category(e.categoryId);
    final type = store.typeOf(e);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    text.color = p.accentText;
    final outline = outlineOf(_liveText);

    final article = Card(
      child: Padding(
        padding: EdgeInsets.all(wide ? 28 : 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<String>(
                  value: cat?.id,
                  hint: Text(tr('Kategorie wählen')),
                  underline: const SizedBox(),
                  borderRadius: BorderRadius.circular(10),
                  items: [
                    for (final c in store.allCategories)
                      DropdownMenuItem(value: c.id, child: CategoryChip(name: categoryLabel(store, c), color: p.category(c.color))),
                  ],
                  onChanged: (id) {
                    if (id == null) return;
                    e.categoryId = id;
                    store.saveEntry(e);
                  },
                ),
                if (type != null)
                  InkWell(borderRadius: BorderRadius.circular(99), onTap: () => _chooseType(e), child: TypeChip(type: type))
                else
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: p.muted, visualDensity: VisualDensity.compact),
                    onPressed: () => _chooseType(e),
                    icon: const Icon(Icons.badge_outlined, size: 16),
                    label: Text(tr('Typ'), style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
            TextField(
              controller: title,
              autofocus: widget.isNew,
              onChanged: (_) => _changed(),
              style: TextStyle(fontSize: wide ? 28 : 22, fontWeight: FontWeight.w700, color: p.ink),
              decoration: InputDecoration(
                hintText: tr('Titel'),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            Text(
              tr('Angelegt am {0} Uhr{1}', {'0': DateFormat(tr('d. MMMM yyyy, HH:mm')).format(e.createdAt), '1': store.showIdeasInCalendar ? tr(' · erscheint im Kalender an diesem Tag') : ''}),
              style: TextStyle(fontSize: 13, color: p.muted),
            ),
            const SizedBox(height: 12),
            TagEditor(entry: e),
            const SizedBox(height: 8),
            TextField(
              controller: text,
              focusNode: _textFocus,
              onChanged: (_) => _changed(),
              maxLines: null,
              minLines: 10,
              keyboardType: TextInputType.multiline,
              style: TextStyle(fontSize: 15, height: 1.6, color: p.ink),
              decoration: InputDecoration(
                hintText: tr('Notizen, Gedanken, Links …'),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
            ),
            RecognizedNames(entry: e, text: _liveText),
          ],
        ),
      ),
    );

    final hasParts = e.parentId != null || store.partsOf(e).isNotEmpty;
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (type != null) ...[SteckbriefCard(entry: e, type: type), const SizedBox(height: 16)],
        if (outline.length >= 2) ...[OutlineCard(items: outline, onJump: _jumpTo), const SizedBox(height: 16)],
        if (type != null || store.relationsOf(e).isNotEmpty) ...[RelationsCard(entry: e), const SizedBox(height: 16)],
        if (type != null || hasParts) ...[PartsCard(entry: e), const SizedBox(height: 16)],
        _LinksCard(entry: e),
        const SizedBox(height: 16),
        _EventsCard(entry: e),
        if (store.boardsOfEntry(e.id).isNotEmpty || store.mapsOfEntry(e).isNotEmpty) ...[
          const SizedBox(height: 16),
          _BoardsCard(entry: e),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Dateiablage'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
                const SizedBox(height: 12),
                _FilesView(entry: e),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _addFiles,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: Text(tr('Dateien hinzufügen')),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Erinnerung'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
                const SizedBox(height: 6),
                Text(tr('Erscheint im Kalender und als Benachrichtigung.'),
                    style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
                const SizedBox(height: 12),
                if (e.reminderAt == null)
                  OutlinedButton.icon(
                    onPressed: _pickReminder,
                    icon: const Icon(Icons.notifications_none, size: 18),
                    label: Text(tr('Erinnerung setzen')),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: p.reminder, side: BorderSide(color: p.reminder)),
                          onPressed: _pickReminder,
                          icon: const Icon(Icons.notifications_active_outlined, size: 18),
                          label: Text(DateFormat(tr('d. MMM yyyy, HH:mm')).format(e.reminderAt!)),
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Erinnerung entfernen'),
                        onPressed: () {
                          e.reminderAt = null;
                          store.saveEntry(e);
                        },
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );

    final trail = widget.trail;
    final page = Scaffold(
      appBar: AppBar(
        title: Text(trail?.backLabel(store) ?? tr('Zurück'), style: TextStyle(fontSize: 15)),
        actions: [
          if (trail != null && trail.canForward)
            IconButton(tooltip: tr('Vorwärts (Alt+→)'), onPressed: trail.forward, icon: const Icon(Icons.arrow_forward)),
          if (MediaQuery.sizeOf(context).width >= 600)
            TextButton.icon(
              onPressed: () => store.setEntryDone(e, !e.done),
              icon: _doneIcon(e, p),
              label: Text(e.done ? tr('Erledigt {0}', {'0': DateFormat(tr('d.M.')).format(e.doneAt!)}) : tr('Erledigt')),
            )
          else
            IconButton(
              tooltip: e.done ? tr('Haken entfernen') : tr('Als erledigt abhaken'),
              onPressed: () => store.setEntryDone(e, !e.done),
              icon: _doneIcon(e, p),
            ),
          IconButton(
            tooltip: e.pinned ? tr('Nicht mehr anheften') : tr('Anheften (steht dann oben)'),
            onPressed: () => store.togglePinned(e),
            icon: Icon(e.pinned ? Icons.push_pin : Icons.push_pin_outlined),
          ),
          IconButton(
            tooltip: tr('Exportieren (Markdown mit Anhängen)'),
            onPressed: () => exportEntriesFlow(context, [e], e.title.trim().isEmpty ? tr('Idee') : e.title),
            icon: const Icon(Icons.ios_share_outlined),
          ),
          IconButton(tooltip: tr('Eintrag löschen'), onPressed: _delete, icon: const Icon(Icons.delete_outline)),
          // Mehrere Ideen tief: in einem Schritt dorthin zurück, wo die erste geöffnet wurde.
          if (trail != null && trail.deep)
            IconButton(tooltip: tr('Schließen'), onPressed: trail.close, icon: const Icon(Icons.close)),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(wide ? 32 : 12, 8, wide ? 32 : 12, 32),
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: article),
                  const SizedBox(width: 24),
                  Expanded(child: side),
                ],
              )
            : Column(children: [article, const SizedBox(height: 16), side]),
      ),
    );
    // Beim Schließen sofort speichern: gerade Getipptes zählt schon, wenn geprüft wird, ob die Idee leer ist.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_save());
      },
      child: FileTarget(
        onFiles: _takeFiles,
        hint: (_) => tr('Zu dieser Idee hinzufügen'),
        paste: true,
        pasteInFields: true,
        child: page,
      ),
    );
  }

  Widget _doneIcon(Entry e, Palette p) =>
      Icon(e.done ? Icons.check_circle : Icons.radio_button_unchecked, color: e.done ? p.kind(DayItemKind.event) : null);
}

/// Verknüpfte Ideen: in beiden Ideen sichtbar, ein Tipp öffnet die andere Idee.
class _LinksCard extends StatelessWidget {
  const _LinksCard({required this.entry});
  final Entry entry;

  Future<void> _add(BuildContext context) async {
    final store = AppScope.of(context);
    final exclude = {entry.id, ...store.linkedEntries(entry).map((e) => e.id)};
    final picked = await showDialog<Entry>(context: context, builder: (_) => EntryPicker(exclude: exclude));
    if (picked != null) await store.addLink(entry, picked);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final linked = store.linkedEntries(entry);
    final nearby = store.sameSectionEntries(entry);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Verknüpfte Ideen'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
            const SizedBox(height: 8),
            if (linked.isEmpty && nearby.isEmpty)
              Text(tr('Noch keine.'),
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
            for (final l in linked)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.link, color: _catColor(context, l)),
                    title: Text(l.title.isEmpty ? tr('Ohne Titel') : l.title, overflow: TextOverflow.ellipsis),
                    subtitle: Text(store.category(l.categoryId)?.name ?? '', overflow: TextOverflow.ellipsis),
                    onTap: () => openEntry(context, l),
                    trailing: IconButton(
                      tooltip: tr('Verknüpfung entfernen'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => store.removeLink(entry, l),
                    ),
                  ),
                ),
              ),
            // Liegen im selben Abschnitt eines Storyboards: gelten als verknüpft, solange sie dort liegen.
            for (final MapEntry(key: l, value: where) in nearby.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.crop_free, color: _catColor(context, l)),
                    title: Text(l.title.isEmpty ? tr('Ohne Titel') : l.title, overflow: TextOverflow.ellipsis),
                    subtitle: Text(tr('Im selben Abschnitt: {0}', {'0': where}), overflow: TextOverflow.ellipsis),
                    onTap: () => openEntry(context, l),
                  ),
                ),
              ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add_link, size: 18),
              label: Text(tr('Idee verknüpfen')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rückverweis: auf welchen Storyboards die Idee liegt. Ein Tipp öffnet das Board.
class _BoardsCard extends StatelessWidget {
  const _BoardsCard({required this.entry});
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final boards = store.boardsOfEntry(entry.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Liegt auf'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
            const SizedBox(height: 8),
            for (final b in boards)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.account_tree_outlined, color: p.accent),
                    title: Text(b.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text(_where(b), overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.of(context).popUntil((r) => r.isFirst);
                      storyboardRequest.value = b.id;
                    },
                  ),
                ),
              ),
            for (final m in store.mapsOfEntry(entry))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.map_outlined, color: p.accent),
                    title: Text(m.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text(tr('Karte'), overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.of(context).popUntil((r) => r.isFirst);
                      mapRequest.value = m.id;
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Name des Abschnitts, in dem die Karte liegt (oder „Storyboard“).
  String _where(Board b) {
    final names = <String>{};
    for (final c in b.cards.where((c) => c.kind == CardKind.idea && c.entryId == entry.id)) {
      final g = b.groupAt(c);
      names.add(g == null ? tr('Ohne Abschnitt') : (g.title.isEmpty ? tr('Abschnitt') : g.title));
    }
    return names.join(', ');
  }
}

/// Mit der Idee verknüpfte Termine; ein Tipp öffnet den Termin.
class _EventsCard extends StatelessWidget {
  const _EventsCard({required this.entry});
  final Entry entry;

  Future<void> _add(BuildContext context) async {
    final store = AppScope.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(tr('Neuen Termin anlegen')),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            ListTile(
              leading: const Icon(Icons.event),
              title: Text(tr('Vorhandenen Termin aussuchen')),
              onTap: () => Navigator.pop(c, 'pick'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'new') {
      await showEventDialog(context, day: DateTime.now(), linkTo: entry);
    } else if (choice == 'pick') {
      final exclude = {
        ...store.eventsOfEntry(entry).map((e) => e.id),
        ...entry.calendarLinks.map((l) => l.key),
      };
      final picked = await showDialog<Object>(context: context, builder: (_) => _EventPicker(exclude: exclude));
      if (picked is CalEvent) await store.linkEvent(picked, entry);
      if (picked is ExternalEvent) await store.linkExternal(picked, entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final events = store.eventsOfEntry(entry);
    final external = store.externalOfEntry(entry);
    Widget tile({required Color color, required String title, required String subtitle, VoidCallback? onTap, required VoidCallback onRemove}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
            child: ListTile(
              dense: true,
              leading: Icon(Icons.event, color: color),
              title: Text(title, overflow: TextOverflow.ellipsis),
              subtitle: Text(subtitle, overflow: TextOverflow.ellipsis),
              onTap: onTap,
              trailing: IconButton(
                tooltip: tr('Verknüpfung entfernen'),
                icon: const Icon(Icons.close, size: 18),
                onPressed: onRemove,
              ),
            ),
          ),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Termine'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.ink)),
            const SizedBox(height: 8),
            if (events.isEmpty && external.isEmpty)
              Text(tr('Noch keine.'),
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
            for (final ev in events)
              tile(
                color: p.kind(DayItemKind.event),
                title: ev.title,
                subtitle: eventDateLabel(ev),
                onTap: () => showEventDialog(context, existing: ev),
                onRemove: () => store.unlinkEvent(ev, entry),
              ),
            for (final (link, live) in external)
              tile(
                color: live == null ? p.muted : p.category(live.feed.color),
                title: live?.title ?? link.title,
                subtitle: [
                  dateLabel(live?.start ?? link.start, live?.allDay ?? link.allDay),
                  live?.feed.name ?? tr('nicht mehr im Abo'),
                ].join(' · '),
                onTap: live == null ? null : () => showExternalEventDialog(context, live),
                onRemove: () => store.unlinkExternal(link.key, entry),
              ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _add(context),
              icon: const Icon(Icons.event_available, size: 18),
              label: Text(tr('Termin verknüpfen')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Auswahl eines Termins (eigene und aus Abos), kommende zuerst, mit Suche.
class _EventPicker extends StatefulWidget {
  const _EventPicker({required this.exclude});
  final Set<String> exclude;

  @override
  State<_EventPicker> createState() => _EventPickerState();
}

class _EventPickerState extends State<_EventPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final q = query.trim().toLowerCase();
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);
    // Eigene Termine und Termine aus Abos (Google) gemeinsam
    final all = <(Object, String, DateTime, bool, Color, String)>[
      for (final e in store.events)
        if (!widget.exclude.contains(e.id)) (e, e.title, e.start, e.allDay, p.kind(DayItemKind.event), tr('Eigener Termin')),
      for (final x in store.externalEvents)
        if (x.key.isNotEmpty && !widget.exclude.contains(x.key))
          (x, x.title, x.start, x.allDay, p.category(x.feed.color), x.feed.name),
    ].where((o) => q.isEmpty || o.$2.toLowerCase().contains(q)).toList()
      ..sort((a, b) => a.$3.compareTo(b.$3));
    // Kommende Termine zuerst (nach Datum), danach vergangene (neueste zuerst)
    final upcoming = all.where((o) => !o.$3.isBefore(startOfToday)).toList();
    final past = all.where((o) => o.$3.isBefore(startOfToday)).toList().reversed;
    final options = [...upcoming, ...past];
    return AlertDialog(
      title: Text(tr('Termin verknüpfen')),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => query = v),
              decoration: InputDecoration(hintText: tr('Termin suchen …'), prefixIcon: Icon(Icons.search, size: 20)),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: options.isEmpty
                  ? Center(child: Text(tr('Kein passender Termin.'), style: TextStyle(color: p.muted)))
                  : ListView(
                      children: [
                        for (final (obj, title, start, allDay, color, source) in options)
                          ListTile(
                            dense: true,
                            leading: Icon(Icons.event, size: 20, color: color),
                            title: Text(title, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${dateLabel(start, allDay)} · $source', overflow: TextOverflow.ellipsis),
                            onTap: () => Navigator.pop(context, obj),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen')))],
    );
  }
}

Color _catColor(BuildContext context, Entry e) {
  final p = Palette.of(context);
  final c = AppScope.of(context).category(e.categoryId);
  return c == null ? p.muted : p.category(c.color);
}

/// Auswahl einer Idee zum Verknüpfen, mit Suche nach Titel und Text. [exclude]: nicht anbieten.
class EntryPicker extends StatefulWidget {
  const EntryPicker({super.key, this.exclude = const {}, this.only, this.title});
  final Set<String> exclude;

  /// Nur diese Ideen zur Auswahl (z. B. die einer Welt oder eines Typs).
  final List<Entry>? only;
  final String? title;

  @override
  State<EntryPicker> createState() => _EntryPickerState();
}

class _EntryPickerState extends State<EntryPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final taken = widget.exclude;
    final options = (widget.only ?? store.entries)
        .where((e) => !taken.contains(e.id) && !e.isEmpty)
        .where((e) => matchesQuery(store.searchText(e), query))
        .toList();
    return AlertDialog(
      title: Text(widget.title ?? tr('Idee verknüpfen')),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => query = v),
              decoration: InputDecoration(hintText: tr('Idee suchen …'), prefixIcon: Icon(Icons.search, size: 20)),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: options.isEmpty
                  ? Center(child: Text(tr('Keine passende Idee.'), style: TextStyle(color: p.muted)))
                  : ListView(
                      children: [
                        for (final e in options)
                          ListTile(
                            dense: true,
                            leading: CircleAvatar(radius: 5, backgroundColor: _catColor(context, e)),
                            title: Text(e.title.isEmpty ? tr('Ohne Titel') : e.title, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              e.text.replaceAll('\n', ' '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(context, e),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen')))],
    );
  }
}

/// Tags einer Idee: vorhandene als Etiketten, darunter ein Eingabefeld mit Vorschlägen.
class TagEditor extends StatefulWidget {
  const TagEditor({super.key, required this.entry, this.autofocus = false});
  final Entry entry;
  final bool autofocus;

  @override
  State<TagEditor> createState() => TagEditorState();
}

class TagEditorState extends State<TagEditor> {
  final input = TextEditingController();
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _add(String raw) async {
    final store = AppScope.of(context);
    for (final part in raw.split(',')) {
      await store.addTag(widget.entry, part);
    }
    input.clear();
    setState(() {});
    focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final e = widget.entry;
    final typed = normalizeTag(input.text);
    // Schon vor dem Tippen: die meistbenutzten Tags als Vorschläge.
    final counts = store.tagCounts;
    final suggestions = typed.isEmpty
        ? ((counts.keys.where((t) => !e.tags.contains(t)).toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!)))
            .take(8)
            .toList())
        : counts.keys.where((t) => t.contains(typed) && !e.tags.contains(t)).take(8).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.sell_outlined, size: 18, color: p.muted),
            for (final t in e.tags)
              InputChip(
                avatar: TagColorDot(tag: t, size: 12),
                label: Text('#$t', style: TextStyle(color: tagColorOf(context, t))),
                tooltip: tr('Antippen: Farbe wählen'),
                visualDensity: VisualDensity.compact,
                onPressed: () => pickTagColor(context, t),
                onDeleted: () => store.removeTag(e, t),
                deleteButtonTooltipMessage: tr('Tag entfernen'),
              ),
            SizedBox(
              width: 180,
              child: TextField(
                controller: input,
                focusNode: focus,
                onChanged: (v) {
                  if (v.contains(',')) {
                    _add(v);
                  } else {
                    setState(() {});
                  }
                },
                onSubmitted: _add,
                style: TextStyle(fontSize: 14, color: p.ink),
                decoration: InputDecoration(
                  hintText: tr('Tag hinzufügen …'),
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ],
        ),
        if ((focus.hasFocus || typed.isNotEmpty) && (suggestions.isNotEmpty || typed.isNotEmpty))
          TextFieldTapRegion(
            child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in suggestions)
                  ActionChip(
                    avatar: TagColorDot(tag: t, size: 10),
                    label: Text('#$t'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _add(t),
                  ),
                if (typed.isNotEmpty && !suggestions.contains(typed) && !e.tags.contains(typed))
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: Text(tr('Neu: #{typed}', {'typed': typed})),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _add(typed),
                  ),
              ],
            ),
          ),
          ),
      ],
    );
  }
}

/// Öffnet eine angehängte Datei mit dem passenden Programm des Systems.
Future<void> openFileExternally(BuildContext context, String path) async {
  final res = await OpenFilex.open(path);
  if (res.type != ResultType.done && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Konnte Datei nicht öffnen: {0}', {'0': res.message}))));
  }
}

/// Kleine Bildvorschau (z. B. im Storyboard-Seitenfeld): alle Bilder als Raster. Antippen öffnet das Bild.
class ImagePreviewGrid extends StatelessWidget {
  const ImagePreviewGrid({super.key, required this.entry, this.columns = 3});
  final Entry entry;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final images = entry.files.where(isImageFile).toList();
    if (images.isEmpty) return const SizedBox.shrink();
    return GridView.count(
      crossAxisCount: columns,
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      childAspectRatio: 4 / 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        for (final img in images)
          Tooltip(
            message: img,
            child: Material(
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: () => openFileExternally(context, store.filePath(entry, img)),
                child: Ink.image(
                  image: thumbnailImage(store.filePath(entry, img), 600),
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FilesView extends StatelessWidget {
  const _FilesView({required this.entry});
  final Entry entry;

  Future<void> _open(BuildContext context, String path) => openFileExternally(context, path);

  Future<void> _remove(BuildContext context, String name) async {
    final store = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Datei entfernen?')),
        content: Text(name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Entfernen'))),
        ],
      ),
    );
    if (ok == true) await store.removeFile(entry, name);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final images = entry.files.where(isImageFile).toList();
    final docs = entry.files.where((f) => !isImageFile(f)).toList();
    if (entry.files.isEmpty) {
      return Text(tr('Noch keine Dateien.'), style: TextStyle(fontSize: 13, color: p.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (images.isNotEmpty)
          GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 4 / 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final img in images)
                Tooltip(
                  message: img,
                  child: Material(
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => _open(context, store.filePath(entry, img)),
                      onLongPress: () => _remove(context, img),
                      onSecondaryTap: () => _remove(context, img),
                      child: Ink.image(
                        image: thumbnailImage(store.filePath(entry, img), 1000),
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        if (images.isNotEmpty && docs.isNotEmpty) const SizedBox(height: 8),
        for (final d in docs)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.description_outlined, color: p.holiday),
                title: Text(d, overflow: TextOverflow.ellipsis),
                onTap: () => _open(context, store.filePath(entry, d)),
                trailing: IconButton(
                  tooltip: tr('Datei entfernen'),
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _remove(context, d),
                ),
              ),
            ),
          ),
        if (images.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('Antippen: öffnen · lange drücken: entfernen'),
                style: TextStyle(fontSize: 11, color: p.muted)),
          ),
      ],
    );
  }
}
