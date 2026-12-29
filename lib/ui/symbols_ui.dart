import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../i18n.dart';
import '../map_assets.dart';
import 'theme.dart';

/// Ein Symbol aus der Bibliothek, eingefärbt in [color].
class SymbolImage extends StatelessWidget {
  const SymbolImage({super.key, required this.symbol, required this.size, required this.color});
  final MapSymbol symbol;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Image.asset(
        symbol.asset,
        width: size,
        height: size,
        color: color,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Icon(Icons.help_outline, size: size, color: color),
      );
}

/// Symbol wählen. Ergebnis: Symbol-ID, `''` für „Kein Symbol“, `null` bei Abbrechen.
Future<String?> showSymbolPicker(BuildContext context, {String? current, Color? color}) =>
    showDialog<String>(context: context, builder: (_) => _SymbolPicker(current: current, color: color));

class _SymbolPicker extends StatefulWidget {
  const _SymbolPicker({this.current, this.color});
  final String? current;
  final Color? color;

  @override
  State<_SymbolPicker> createState() => _SymbolPickerState();
}

class _SymbolPickerState extends State<_SymbolPicker> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final size = MediaQuery.sizeOf(context);
    final query = q.toLowerCase();
    bool hit(MapSymbol s) => query.isEmpty || '${s.de} ${s.en}'.toLowerCase().contains(query);
    final groups = [
      for (final g in symbolGroups)
        if (g.symbols.any(hit)) (g, g.symbols.where(hit).toList()),
    ];
    Widget tile(MapSymbol s) {
      final selected = s.id == widget.current;
      return Tooltip(
        message: s.name,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.pop(context, s.id),
          child: Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? p.accent.withValues(alpha: .18) : p.card,
              border: Border.all(color: selected ? p.accent : p.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SymbolImage(symbol: s, size: 34, color: widget.color ?? p.ink),
          ),
        ),
      );
    }

    return AlertDialog(
      title: Text(tr('Symbol wählen')),
      content: SizedBox(
        width: size.width < 600 ? size.width : 560,
        height: size.height * .7,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            autofocus: true,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Symbole durchsuchen …')),
            onChanged: (v) => setState(() => q = v.trim()),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: groups.isEmpty
                ? Center(child: Text(tr('Kein Symbol gefunden.'), style: TextStyle(color: p.muted)))
                : ListView(children: [
                    for (final (g, list) in groups) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 12, 2, 6),
                        child: Text(g.name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
                      ),
                      Wrap(spacing: 6, runSpacing: 6, children: [for (final s in list) tile(s)]),
                    ],
                  ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => showMapCredits(context), child: Text(tr('Credits'))),
        if (widget.current != null) TextButton(onPressed: () => Navigator.pop(context, ''), child: Text(tr('Kein Symbol'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
      ],
    );
  }
}

/// Herkunft der eingebauten Symbole, Stempel und Pergamente.
Future<void> showMapCredits(BuildContext context) => showDialog<void>(
      context: context,
      builder: (c) {
        final p = Palette.of(c);
        Widget link(String text, String url) => InkWell(
              onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(text, style: TextStyle(color: p.accent, decoration: TextDecoration.underline)),
              ),
            );
        final body = TextStyle(color: p.ink, height: 1.4);
        final head = TextStyle(fontWeight: FontWeight.w600, color: p.ink);
        return AlertDialog(
          title: Text(tr('Credits')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(tr('Symbole'), style: head),
                const SizedBox(height: 4),
                Text(tr('Von game-icons.net, Lizenz CC BY 3.0. Zeichner: {0}.', {'0': symbolAuthors.join(', ')}), style: body),
                link('game-icons.net', 'https://game-icons.net'),
                link('CC BY 3.0', 'https://creativecommons.org/licenses/by/3.0/'),
                const SizedBox(height: 14),
                Text(tr('Stempel und Pergament'), style: head),
                const SizedBox(height: 4),
                Text(tr('„Cartography Pack“ von Kenney, Lizenz CC0 (frei).'), style: body),
                link('kenney.nl', 'https://kenney.nl'),
                const SizedBox(height: 14),
                Text(tr('Kartenschrift'), style: head),
                const SizedBox(height: 4),
                Text(tr('IM FELL English, digital umgesetzt von Igino Marini, Lizenz OFL 1.1 (frei).'), style: body),
                link('iginomarini.com', 'https://iginomarini.com/fell/'),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Schließen')))],
        );
      },
    );
