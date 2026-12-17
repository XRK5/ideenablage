import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../main.dart';
import '../storyboard_model.dart';
import '../storyboard_prompt.dart';
import 'theme.dart';

/// Seitenleiste „Als Prompt“: Zweck wählen, Text ansehen (und anpassen), in die Zwischenablage kopieren.
class PromptPanel extends StatefulWidget {
  const PromptPanel({super.key, required this.board, required this.onClose});
  final Board board;
  final VoidCallback onClose;

  @override
  State<PromptPanel> createState() => _PromptPanelState();
}

class _PromptPanelState extends State<PromptPanel> {
  PromptPurpose purpose = PromptPurpose.studyNotes;
  final own = TextEditingController();
  final text = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (text.text.isEmpty) _build();
  }

  @override
  void dispose() {
    own.dispose();
    text.dispose();
    super.dispose();
  }

  void _build() {
    final store = AppScope.of(context);
    final instruction = purpose == PromptPurpose.custom ? own.text : purpose.instruction;
    text.text = buildBoardPrompt(widget.board, instruction, (c) {
      switch (c.kind) {
        case CardKind.idea:
          final e = c.entryId == null ? null : store.entry(c.entryId!);
          if (e == null || e.deleted) return null;
          return (title: e.title.isEmpty ? tr('Ohne Titel') : e.title, text: e.text, tags: e.tags);
        case CardKind.note:
          final lines = c.text.trim().split('\n');
          if (lines.first.trim().isEmpty) return null;
          return (title: lines.first.trim(), text: lines.skip(1).join('\n'), tags: const <String>[]);
        default:
          return null;
      }
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: text.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Prompt kopiert.'))));
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(tr('Als Prompt'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.ink)),
              ),
              IconButton(tooltip: tr('Schließen'), onPressed: widget.onClose, icon: const Icon(Icons.close)),
            ],
          ),
          Text(tr('Für Claude, ChatGPT & Co. Kopieren und dort einfügen.'), style: TextStyle(fontSize: 13, color: p.muted)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final x in PromptPurpose.values)
                ChoiceChip(
                  label: Text(x.label),
                  selected: purpose == x,
                  onSelected: (_) => setState(() {
                    purpose = x;
                    _build();
                  }),
                ),
            ],
          ),
          if (purpose == PromptPurpose.custom) ...[
            const SizedBox(height: 12),
            TextField(
              controller: own,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: tr('Was soll die KI damit machen?')),
              onChanged: (_) => setState(_build),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _copy,
            icon: const Icon(Icons.copy, size: 18),
            label: Text(tr('In Zwischenablage kopieren')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            minLines: 8,
            // Kein eigenes Scrollen im Feld: Es wächst mit dem Text, gescrollt wird nur das ganze Panel.
            // Sonst „fängt“ das Feld auf dem Handy jede Wischbewegung und man kommt nicht mehr nach oben.
            maxLines: null,
            style: TextStyle(fontSize: 12, height: 1.4, color: p.ink),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
        ],
      ),
    );
  }
}
