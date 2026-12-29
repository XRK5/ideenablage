import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../map_assets.dart';
import '../models.dart';
import '../store.dart';
import '../worldbuilding.dart';
import 'board.dart';
import 'theme.dart';
import 'worlds_ui.dart';

const _touch = {TargetPlatform.android, TargetPlatform.iOS};

/// Bild, das eine Karte oben zeigt (null = kompakte Karte ohne Bild).
String? cardImage(AppStore store, Entry e) => store.typeOf(e) != null ? portraitOf(store, e) : e.files.where(isImageFile).firstOrNull;

/// Karten einer Gruppe in Reihen. Reihen ohne Bild sind niedriger; steht eine Karte ohne Bild neben
/// einer mit Bild, zeigt sie dafür mehr Text.
class EntryRows extends StatelessWidget {
  const EntryRows({super.key, required this.entries, required this.maxWidth, required this.cardOf});
  final List<Entry> entries;

  /// Eine Karte ist höchstens so breit.
  final double maxWidth;
  final Widget Function(Entry e) cardOf;

  static const gap = 16.0, withImage = 296.0, compact = 200.0;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    return SliverLayoutBuilder(
      builder: (context, box) {
        final cols = math.max(1, (box.crossAxisExtent / (maxWidth + gap)).ceil());
        final rows = (entries.length / cols).ceil();
        double height(int row) {
          for (var i = row * cols; i < math.min(entries.length, (row + 1) * cols); i++) {
            if (cardImage(store, entries[i]) != null) return withImage;
          }
          return compact;
        }

        final heights = [for (var r = 0; r < rows; r++) height(r)];
        return SliverVariedExtentList.builder(
          itemCount: rows,
          itemExtentBuilder: (i, _) => i < rows ? heights[i] + (i == rows - 1 ? 0 : gap) : null,
          itemBuilder: (context, r) => Padding(
            padding: EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: gap),
                  Expanded(child: r * cols + c < entries.length ? cardOf(entries[r * cols + c]) : const SizedBox()),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Karte auf der Pinnwand mit Menü (Rechtsklick, am Handy halten) und, wo die Reihenfolge es erlaubt,
/// zum Ziehen an eine andere Stelle (am PC einfach ziehen, am Handy halten und ziehen).
class WallCard extends StatefulWidget {
  const WallCard({
    super.key,
    required this.entry,
    required this.draggable,
    required this.selecting,
    required this.picked,
    required this.onTap,
    required this.onMenu,
  });
  final Entry entry;
  final bool draggable;

  /// Mehrere Karten werden gerade markiert; [picked]: diese gehört dazu.
  final bool selecting, picked;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  State<WallCard> createState() => _WallCardState();
}

class _WallCardState extends State<WallCard> {
  bool _hover = false;

  /// Handy: wie weit die gehaltene Karte gezogen wurde. Ohne Ziehen losgelassen öffnet sich das Menü.
  double _way = 0;

  Offset get _middle {
    final box = context.findRenderObject() as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final touch = _touch.contains(Theme.of(context).platform);
    final card = EntryCard(entry: widget.entry, onTap: widget.onTap, onMenu: widget.onMenu);

    if (widget.selecting) {
      return Stack(
        fit: StackFit.expand,
        children: [
          card,
          Material(
            color: widget.picked ? p.accent.withValues(alpha: .10) : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: widget.picked ? BorderSide(color: p.accent, width: 3) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onSecondaryTapDown: (d) => widget.onMenu(d.globalPosition),
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Container(
                    decoration: BoxDecoration(color: p.card, shape: BoxShape.circle),
                    child: Icon(
                      widget.picked ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 26,
                      color: widget.picked ? p.accent : p.muted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (!widget.draggable) {
      return touch ? GestureDetector(onLongPressStart: (d) => widget.onMenu(d.globalPosition), child: card) : card;
    }
    return LayoutBuilder(
      builder: (context, box) {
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
                onDragStarted: () => _way = 0,
                onDragUpdate: (d) => _way += d.delta.distance,
                onDragEnd: (_) {
                  if (_way < 12 && mounted) widget.onMenu(_middle);
                },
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
  const EntryCard({super.key, required this.entry, required this.onTap, required this.onMenu});
  final Entry entry;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final cat = store.category(entry.categoryId);
    final color = cat == null ? p.muted : p.category(cat.color);
    final type = store.typeOf(entry);
    final image = cardImage(store, entry);
    final n = entry.files.length;
    final links = store.linkedEntries(entry).length;

    final chips = Row(
      children: [
        if (cat != null) Flexible(child: CategoryChip(name: cat.name, color: color)),
        if (cat != null && type != null) const SizedBox(width: 6),
        if (type != null) Flexible(child: TypeChip(type: type)),
      ],
    );
    final title = Text(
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
    );
    final pin = Tooltip(
      message: tr('Angeheftet'),
      child: Icon(Icons.push_pin, size: 16, color: color),
    );

    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onSecondaryTapDown: (d) => onMenu(d.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (image != null)
              SizedBox(
                height: 120,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image(
                      image: thumbnailImage(store.filePath(entry, image), 800),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: color.withValues(alpha: .12),
                        child: Icon(Icons.attach_file, color: color, size: 32),
                      ),
                    ),
                    if (entry.pinned)
                      Positioned(top: 8, right: 8, child: CircleAvatar(radius: 14, backgroundColor: p.card, child: pin)),
                  ],
                ),
              )
            else
              Container(height: 4, color: color.withValues(alpha: .55)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (image != null) ...[
                      chips,
                      const SizedBox(height: 8),
                      title,
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (type != null || symbolById(entry.symbol) != null) ...[
                            EntryAvatar(entry: entry, size: 40),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [Expanded(child: chips), if (entry.pinned) pin]),
                                const SizedBox(height: 8),
                                title,
                              ],
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 4),
                    Expanded(child: _WholeLines(entry.text)),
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
                              child: Icon(
                                entry.done ? Icons.check_circle : Icons.radio_button_unchecked,
                                size: 18,
                                color: entry.done ? p.kind(DayItemKind.event) : p.muted,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            entry.done ? tr('Erledigt {0}', {'0': relativeDate(entry.doneAt!)}) : relativeDate(entry.createdAt),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ),
                        if (links > 0) ...[
                          Icon(Icons.link, size: 14, color: p.muted),
                          Text(' $links', style: TextStyle(fontSize: 12, color: p.muted)),
                          const SizedBox(width: 8),
                        ],
                        if (entry.reminderAt != null) ...[
                          Icon(Icons.notifications_active_outlined, size: 14, color: p.reminder),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            n == 0 ? tr('Nur Text') : (n == 1 ? tr('1 Datei') : tr('{n} Dateien', {'n': n})),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ),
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
    return Opacity(
      opacity: .6,
      child: ColorFiltered(colorFilter: greyscale, child: card),
    );
  }
}

/// So viele Zeilen Text, wie ganz hineinpassen (keine halb abgeschnittene Zeile).
class _WholeLines extends StatelessWidget {
  const _WholeLines(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    const size = 13.0, height = 1.4;
    final line = MediaQuery.textScalerOf(context).scale(size) * height;
    return LayoutBuilder(
      builder: (context, box) {
        final n = (box.maxHeight / line + .01).floor();
        if (n < 1) return const SizedBox.shrink();
        return Text(
          text,
          maxLines: n,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: size, height: height, color: Palette.of(context).muted),
        );
      },
    );
  }
}
