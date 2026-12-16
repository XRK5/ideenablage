import 'i18n.dart';
import 'storyboard_model.dart';

/// Wofür der Prompt aus einem Storyboard gedacht ist.
enum PromptPurpose { studyNotes, summary, quiz, story, custom }

extension PromptPurposeText on PromptPurpose {
  String get label => switch (this) {
        PromptPurpose.studyNotes => tr('Lernzettel'),
        PromptPurpose.summary => tr('Zusammenfassung'),
        PromptPurpose.quiz => tr('Quizfragen'),
        PromptPurpose.story => tr('Geschichte schreiben'),
        PromptPurpose.custom => tr('Eigene Anweisung'),
      };

  /// Anweisung am Anfang des Prompts (bei [PromptPurpose.custom] leer).
  String get instruction => switch (this) {
        PromptPurpose.studyNotes => tr(
            'Erstelle aus dem folgenden Storyboard einen übersichtlichen Lernzettel. Gliedere ihn nach den Abschnitten in der angegebenen Reihenfolge, fasse jede Karte in kurzen Stichpunkten zusammen und hebe die wichtigsten Begriffe hervor.'),
        PromptPurpose.summary => tr(
            'Erstelle eine strukturierte Zusammenfassung des folgenden Storyboards: eine kurze Einleitung, danach je Abschnitt die Kernaussagen und am Ende ein Fazit.'),
        PromptPurpose.quiz => tr(
            'Erstelle aus dem folgenden Storyboard 10 Quizfragen, gemischt aus Multiple Choice und offenen Fragen. Sammle die Lösungen am Ende.'),
        PromptPurpose.story => tr(
            'Das folgende Storyboard ist der Plan einer Geschichte. Schreibe daraus eine zusammenhängende Erzählung, die den Abschnitten in dieser Reihenfolge folgt und die Ideen und Verbindungen aufgreift.'),
        PromptPurpose.custom => '',
      };
}

/// Was der Prompt über eine Karte wissen muss.
typedef PromptCard = ({String title, String text, List<String> tags});

/// Baut den Prompt: Anweisung, dann das Board als gegliederter Text (Abschnitte in der Reihenfolge der
/// Zeitleiste, Karten zeilenweise), am Ende die Verbindungen. [describe] liefert Titel, Text und Tags einer
/// Karte; `null` = Karte weglassen (z. B. Sprungkarten).
String buildBoardPrompt(Board b, String instruction, PromptCard? Function(BoardCard c) describe) {
  final out = StringBuffer();
  if (instruction.trim().isNotEmpty) {
    out
      ..writeln(instruction.trim())
      ..writeln();
  }
  out.writeln(tr('Storyboard: {0}', {'0': b.name}));
  final names = <String, String>{};
  void cardLines(List<BoardCard> cards) {
    final sorted = [...cards]..sort((a, c) {
        final dy = a.center.dy - c.center.dy;
        if (dy.abs() > 40) return dy.sign.toInt();
        return a.center.dx.compareTo(c.center.dx);
      });
    for (final c in sorted) {
      final d = describe(c);
      if (d == null) continue;
      names[c.id] = d.title;
      final tags = d.tags.isEmpty ? '' : ' [${d.tags.join(', ')}]';
      out.writeln('- ${d.title}$tags');
      for (final line in d.text.trim().split('\n')) {
        if (line.trim().isNotEmpty) out.writeln('  ${line.trimRight()}');
      }
    }
  }

  var n = 0;
  for (final col in timelineColumns(b)) {
    for (final g in col.groups) {
      n++;
      names[g.id] = g.title;
      out
        ..writeln()
        ..writeln('## $n. ${g.title.trim().isEmpty ? tr('Abschnitt') : g.title.trim()}');
      final members = b.membersOf(g);
      if (members.isEmpty) {
        out.writeln(tr('(leer)'));
      } else {
        cardLines(members);
      }
    }
  }
  final loose = b.cards.where((c) => b.groupAt(c) == null).toList();
  if (loose.any((c) => describe(c) != null)) {
    out
      ..writeln()
      ..writeln('## ${b.groups.isEmpty ? tr('Karten') : tr('Ohne Abschnitt')}');
    cardLines(loose);
  }
  final links = [
    for (final l in b.lines)
      if (names[l.from] != null && names[l.to] != null)
        '- ${names[l.from]} ${l.arrow ? '→' : '–'} ${names[l.to]}${l.label.trim().isEmpty ? '' : ' (${l.label.trim()})'}',
  ];
  if (links.isNotEmpty) {
    out
      ..writeln()
      ..writeln(tr('## Verbindungen'));
    links.forEach(out.writeln);
  }
  return out.toString().trimRight();
}
