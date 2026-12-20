import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../map_assets.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'entry_page.dart';
import 'symbols_ui.dart';
import 'theme.dart';

/// Symbole, aus denen ein Typ wählen kann (Name → Icon).
const typeIcons = <String, IconData>{
  'person': Icons.person_outline,
  'place': Icons.place_outlined,
  'groups': Icons.groups_outlined,
  'shield': Icons.shield_outlined,
  'pets': Icons.pets_outlined,
  'diamond': Icons.diamond_outlined,
  'event': Icons.history_edu_outlined,
  'book': Icons.menu_book_outlined,
  'star': Icons.star_outline,
  'castle': Icons.castle_outlined,
  'language': Icons.translate,
  'ship': Icons.sailing_outlined,
  'magic': Icons.auto_awesome_outlined,
  'plant': Icons.local_florist_outlined,
};

IconData typeIcon(EntryType? t) => typeIcons[t?.icon] ?? Icons.star_outline;

/// Farben für Welten und Typen (hell genug für beide Modi).
const worldColors = <int>[
  0xFF818CF8, 0xFFFCD34D, 0xFF67E8F9, 0xFFF9A8D4, 0xFF86EFAC, 0xFFFDBA74, 0xFFC4B5FD, 0xFFF87171,
];

/// Typfarbe für die Anzeige: im hellen Modus etwas dunkler, damit Schrift lesbar bleibt.
Color typeColor(BuildContext context, EntryType t) {
  final c = Color(t.color);
  return Palette.of(context).dark ? c : Color.lerp(c, Colors.black, .35)!;
}

/// Kleines Typ-Etikett wie das Kategorie-Etikett.
class TypeChip extends StatelessWidget {
  const TypeChip({super.key, required this.type});
  final EntryType type;

  @override
  Widget build(BuildContext context) {
    final color = typeColor(context, type);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(typeIcon(type), size: 12, color: color),
          const SizedBox(width: 4),
          Text(type.name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

/// Bild einer Idee für Steckbrief und Netz: das Bildfeld des Typs (z. B. Porträt), sonst das erste Bild.
String? portraitOf(AppStore store, Entry e) {
  final t = store.typeOf(e);
  if (t != null) {
    for (final f in t.fields.where((f) => f.kind == FieldKind.image)) {
      final name = e.fieldText(f.id);
      if (name.isNotEmpty && e.files.contains(name)) return name;
    }
  }
  return e.files.where(isImageFile).firstOrNull;
}

String initialsOf(String title) {
  final words = title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  return words.take(2).map((w) => w.characters.first.toUpperCase()).join();
}

/// Rundes (Figuren) bzw. abgerundetes Bild einer Idee mit Typfarbe, ohne Bild mit Anfangsbuchstaben.
class EntryAvatar extends StatelessWidget {
  const EntryAvatar({super.key, required this.entry, this.size = 48});
  final Entry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final t = store.typeOf(entry);
    final color = t == null ? p.accent : Color(t.color);
    final img = portraitOf(store, entry);
    final round = t?.id == 'figur';
    final radius = round ? BorderRadius.circular(size) : BorderRadius.circular(size * .22);
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: size,
        height: size,
        child: img != null
            ? Image.file(File(store.filePath(entry, img)), fit: BoxFit.cover, cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => _letters(color))
            : _letters(color),
      ),
    );
  }

  Widget _letters(Color color) {
    final sym = symbolById(entry.symbol);
    return Container(
        color: color,
        alignment: Alignment.center,
        child: sym != null
            ? SymbolImage(symbol: sym, size: size * .7, color: const Color(0xFF141318))
            : Text(initialsOf(entry.title),
            style: TextStyle(fontSize: size * .38, fontWeight: FontWeight.w700, color: const Color(0xFF141318))),
      );
  }
}

/// Dialog: neue Welt anlegen oder vorhandene umbenennen/umfärben/löschen.
Future<World?> showWorldDialog(BuildContext context, {World? existing}) {
  final store = AppScope.of(context);
  final name = TextEditingController(text: existing?.name ?? '');
  var color = existing?.color ?? worldColors[store.worlds.length % worldColors.length];
  return showDialog<World>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        Future<void> save() async {
          final n = name.text.trim();
          if (n.isEmpty) return;
          if (existing != null) {
            existing.name = n;
            existing.color = color;
            await store.saveWorld(existing);
            if (ctx.mounted) Navigator.pop(ctx, existing);
          } else {
            final w = await store.addWorld(n, color);
            if (ctx.mounted) Navigator.pop(ctx, w);
          }
        }

        return AlertDialog(
          title: Text(existing == null ? tr('Neue Welt') : tr('Welt bearbeiten')),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: InputDecoration(labelText: tr('Name'), hintText: tr('z. B. Sternenmeer')),
                  onSubmitted: (_) => save(),
                ),
                if (existing == null) ...[
                  const SizedBox(height: 10),
                  Text(tr('Startet mit einer Kategorie „Ideen“. Weitere legst du darin an oder schiebst bestehende hinein.'),
                      style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in worldColors)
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
                              color: Color(c),
                              borderRadius: BorderRadius.circular(10),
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
            if (existing != null && existing.id != defaultWorldId)
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: ctx,
                    builder: (c2) => AlertDialog(
                      title: Text(tr('Welt löschen?')),
                      content: Text(tr('Ihre Kategorien, Ideen und Boards wandern in „{0}“. Es geht nichts verloren.',
                          {'0': store.world(defaultWorldId)!.name})),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c2, false), child: Text(tr('Abbrechen'))),
                        FilledButton(onPressed: () => Navigator.pop(c2, true), child: Text(tr('Löschen'))),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await store.deleteWorld(existing);
                    if (ctx.mounted) Navigator.pop(ctx);
                  }
                },
                child: Text(tr('Löschen')),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: save, child: Text(existing == null ? tr('Anlegen') : tr('Speichern'))),
          ],
        );
      },
    ),
  );
}

/// Auswahl eines Typs (oder „Kein Typ“). Gibt die Typ-ID zurück, '' für „Kein Typ“, null bei Abbruch.
Future<String?> pickType(BuildContext context, {String? current}) {
  final store = AppScope.of(context);
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .8),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(tr('Typ wählen'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final t in store.types)
              ListTile(
                leading: Icon(typeIcon(t), color: typeColor(c, t)),
                title: Text(t.name),
                subtitle: Text(t.fields.map((f) => f.name).take(4).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
                selected: t.id == current,
                onTap: () => Navigator.pop(c, t.id),
              ),
            ListTile(
              leading: const Icon(Icons.block),
              title: Text(tr('Kein Typ')),
              subtitle: Text(tr('Normale Idee ohne Steckbrief')),
              selected: current == null,
              onTap: () => Navigator.pop(c, ''),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Name der Welt einer Idee als kurzer Zusatz („Eldoria · Figuren“), wenn es mehrere Welten gibt.
String categoryLabel(AppStore store, IdeaCategory c) {
  if (!store.hasSeveralWorlds) return c.name;
  final w = store.world(store.categoryWorld(c));
  return w == null ? c.name : '${w.name} · ${c.name}';
}

/// Farbpunkt einer Welt.
class WorldDot extends StatelessWidget {
  const WorldDot({super.key, required this.world, this.size = 10});
  final World world;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: Color(world.color), borderRadius: BorderRadius.circular(3)),
      );
}

/// Kategorie-Farbe einer Idee (für Punkte und Linien).
Color entryCategoryColor(BuildContext context, Entry e) {
  final p = Palette.of(context);
  final c = AppScope.of(context).category(e.categoryId);
  return c == null ? p.muted : p.category(c.color);
}

/// Text mit erkannten Namen als anklickbare, unterstrichene Verweise (nur Anzeige).
class LinkedText extends StatelessWidget {
  const LinkedText({super.key, required this.entry, required this.onName, this.style, this.maxLines});
  final Entry entry;
  final void Function(Entry other) onName;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final text = entry.text;
    final base = style ?? TextStyle(fontSize: 15, height: 1.6, color: p.ink);
    final hits = entry.noAutoNames ? const <NameHit>[] : store.nameMatcher(store.worldOfEntry(entry)).find(text, exceptId: entry.id);
    final spans = <InlineSpan>[];
    var pos = 0;
    for (final h in hits) {
      if (h.start > pos) spans.add(TextSpan(text: text.substring(pos, h.start)));
      final other = store.entry(h.entryId);
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: other == null ? null : () => onName(other),
            child: Text(text.substring(h.start, h.end),
                style: base.copyWith(
                    color: p.accentText, decoration: TextDecoration.underline, decorationColor: p.accent)),
          ),
        ),
      ));
      pos = h.end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return Text.rich(TextSpan(style: base, children: spans), maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis);
  }
}

/// Textfeld-Steuerung, die erkannte Namen beim Schreiben farbig unterstreicht.
class NameHighlightController extends TextEditingController {
  NameHighlightController({super.text, required this.hits, required this.color});

  /// Liefert die Treffer für den aktuellen Text.
  List<NameHit> Function(String text) hits;
  Color color;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    if (value.composing.isValid && withComposing) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final found = hits(text);
    if (found.isEmpty) return TextSpan(style: style, text: text);
    final out = <TextSpan>[];
    var pos = 0;
    for (final h in found) {
      if (h.start > pos) out.add(TextSpan(text: text.substring(pos, h.start)));
      out.add(TextSpan(
        text: text.substring(h.start, h.end),
        style: TextStyle(color: color, decoration: TextDecoration.underline, decorationColor: color),
      ));
      pos = h.end;
    }
    if (pos < text.length) out.add(TextSpan(text: text.substring(pos)));
    return TextSpan(style: style, children: out);
  }
}

/// Karte einer Idee mit Typ im Lexikon- bzw. Kartenstil, z. B. Liste „Teile“.
class EntryRow extends StatelessWidget {
  const EntryRow({super.key, required this.entry, required this.onTap, this.subtitle, this.trailing});
  final Entry entry;
  final VoidCallback onTap;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final store = AppScope.of(context);
    final t = store.typeOf(entry);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.line)),
        child: ListTile(
          dense: true,
          leading: t == null ? Icon(Icons.notes_outlined, color: entryCategoryColor(context, entry)) : EntryAvatar(entry: entry, size: 28),
          title: Text(entry.title.isEmpty ? tr('Ohne Titel') : entry.title, overflow: TextOverflow.ellipsis),
          subtitle: Text(subtitle ?? t?.name ?? (store.category(entry.categoryId)?.name ?? ''), overflow: TextOverflow.ellipsis),
          onTap: onTap,
          trailing: trailing,
        ),
      ),
    );
  }
}

/// Öffnet eine Idee aus einer Liste heraus (ersetzt die offene, wenn schon eine offen ist).
void openFromList(BuildContext context, Entry e, {bool replace = false}) => openEntry(context, e, replace: replace);

/// Dialog: Beziehung von [from] zu einer anderen Idee anlegen oder bearbeiten.
/// Ohne [to] wird zuerst die andere Idee gewählt (aus derselben Welt).
Future<void> showRelationDialog(BuildContext context, Entry from, {Entry? to, Relation? existing}) async {
  final store = AppScope.of(context);
  var target = to ?? (existing == null ? null : store.entry(existing.to));
  if (target == null) {
    final taken = {from.id, for (final r in store.relationsOf(from)) r.other.id};
    target = await showDialog<Entry>(
      context: context,
      builder: (_) => EntryPicker(
        title: tr('Beziehung zu …'),
        exclude: taken,
        only: store.worldEntries(store.worldOfEntry(from)),
      ),
    );
    if (target == null || !context.mounted) return;
  }
  final other = target;
  var kind = existing?.kind ?? 'freundschaft';
  final label = TextEditingController(text: existing?.label ?? '');
  final back = TextEditingController(text: existing?.back ?? '');
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(tr('{a} und {b}', {'a': from.title, 'b': other.title})),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final k in relationKinds)
                  ChoiceChip(
                    label: Text(relationKindLabel(k)),
                    avatar: CircleAvatar(backgroundColor: Color(relationKindColor(k)), radius: 6),
                    selected: kind == k,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => kind = k),
                  ),
              ]),
              const SizedBox(height: 14),
              TextField(
                controller: label,
                decoration: InputDecoration(
                    labelText: tr('{a} ist für {b} …', {'a': from.title, 'b': other.title}), hintText: tr('z. B. Vater')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: back,
                decoration: InputDecoration(
                    labelText: tr('{a} ist für {b} …', {'a': other.title, 'b': from.title}), hintText: tr('z. B. Tochter')),
              ),
            ],
          ),
        ),
        actions: [
          if (existing != null)
            TextButton(
              onPressed: () async {
                await store.removeRelation(from, existing.id);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(tr('Entfernen')),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(
            onPressed: () async {
              if (existing != null) {
                existing
                  ..kind = kind
                  ..label = label.text.trim()
                  ..back = back.text.trim();
                await store.updateRelation(from, existing);
              } else {
                await store.addRelation(from, other, kind: kind, label: label.text, back: back.text);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(tr('Speichern')),
          ),
        ],
      ),
    ),
  );
}

/// Zeitalter einer Welt festlegen: Name, Kurzzeichen, Reihenfolge (älteste oben).
Future<void> showErasDialog(BuildContext context, World w) async {
  final store = AppScope.of(context);
  final eras = [for (final e in w.eras) Era(id: e.id, name: e.name, short: e.short, backwards: e.backwards)];
  final names = {for (final e in eras) e.id: TextEditingController(text: e.name)};
  final shorts = {for (final e in eras) e.id: TextEditingController(text: e.short)};
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final p = Palette.of(ctx);
        return AlertDialog(
          title: Text(tr('Zeitalter von {0}', {'0': w.name})),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('Älteste oben. Ein Datum ist dann z. B. „245 n. F.“.'), style: TextStyle(fontSize: 13, color: p.muted)),
              const SizedBox(height: 8),
              for (final (i, e) in eras.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Expanded(
                      flex: 3,
                      child: TextField(controller: names[e.id], decoration: InputDecoration(labelText: tr('Name'), hintText: tr('z. B. nach dem Fall'), isDense: true)),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(controller: shorts[e.id], decoration: InputDecoration(labelText: tr('Kürzel'), hintText: tr('n. F.'), isDense: true)),
                    ),
                    IconButton(
                      tooltip: e.backwards ? tr('Jahre zählen rückwärts (z. B. v. F.)') : tr('Jahre zählen vorwärts'),
                      isSelected: e.backwards,
                      onPressed: () => setState(() => e.backwards = !e.backwards),
                      icon: const Icon(Icons.south_west, size: 18),
                      selectedIcon: const Icon(Icons.history, size: 18),
                    ),
                    IconButton(
                      tooltip: tr('Nach oben'),
                      onPressed: i == 0 ? null : () => setState(() => eras.insert(i - 1, eras.removeAt(i))),
                      icon: const Icon(Icons.arrow_upward, size: 18),
                    ),
                    IconButton(
                      tooltip: tr('Entfernen'),
                      onPressed: () => setState(() => eras.removeAt(i)),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ]),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    final e = Era(id: store.newId(), name: '');
                    eras.add(e);
                    names[e.id] = TextEditingController();
                    shorts[e.id] = TextEditingController();
                  }),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Zeitalter hinzufügen')),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Speichern'))),
          ],
        );
      },
    ),
  );
  if (saved != true) return;
  w.eras = [
    for (final e in eras)
      if (names[e.id]!.text.trim().isNotEmpty) Era(id: e.id, name: names[e.id]!.text.trim(), short: shorts[e.id]!.text.trim(), backwards: e.backwards),
  ];
  await store.saveWorld(w);
}
