import 'package:material_ui/material_ui.dart';

typedef MenuEntry = ({String key, IconData icon, String label});

/// Menü an der Stelle [global] (Rechtsklick bzw. Halten), Zeilen mit Symbol.
Future<String?> showIconMenu(BuildContext context, Offset global, List<MenuEntry> items) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  return showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(global & Size.zero, Offset.zero & overlay.size),
    items: [
      for (final i in items)
        PopupMenuItem(
          value: i.key,
          child: Row(children: [Icon(i.icon, size: 18), const SizedBox(width: 12), Flexible(child: Text(i.label, overflow: TextOverflow.ellipsis))]),
        ),
    ],
  );
}
