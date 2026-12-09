import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../holidays.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'theme.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;

    Widget section(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.ink)),
                  const SizedBox(height: 12),
                  ...children,
                ],
              ),
            ),
          ),
        );

    return Scaffold(
      backgroundColor: p.ground,
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(narrow ? 12 : 32, narrow ? 16 : 28, narrow ? 12 : 32, 32),
            children: [
              Text('Einstellungen', style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
              const SizedBox(height: 20),
              section('Darstellung', [
                SegmentedButton<ThemeModeSetting>(
                  segments: const [
                    ButtonSegment(value: ThemeModeSetting.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
                    ButtonSegment(value: ThemeModeSetting.light, label: Text('Hell'), icon: Icon(Icons.light_mode_outlined)),
                    ButtonSegment(value: ThemeModeSetting.dark, label: Text('Dunkel'), icon: Icon(Icons.dark_mode_outlined)),
                  ],
                  selected: {store.themeMode},
                  onSelectionChanged: (s) => store.themeMode = s.first,
                ),
              ]),
              section('Feiertage', [
                DropdownButtonFormField<String>(
                  initialValue: store.bundesland,
                  decoration: const InputDecoration(labelText: 'Bundesland'),
                  items: [
                    for (final e in bundeslaender.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) {
                    if (v != null) store.bundesland = v;
                  },
                ),
                const SizedBox(height: 8),
                Text('Die Feiertage werden in der App berechnet, dafür ist kein Internet nötig.',
                    style: TextStyle(fontSize: 13, color: p.muted)),
              ]),
              section('Abonnierte Kalender', [
                Text(
                  'Hier kannst du z. B. deinen Google Kalender einbinden (nur lesen). In Google Kalender am PC: '
                  'Einstellungen → deinen Kalender auswählen → „Kalender integrieren“ → „Geheime Adresse im iCal-Format“ kopieren '
                  'und hier einfügen.',
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
                ),
                const SizedBox(height: 12),
                for (final f in store.feeds)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(backgroundColor: p.category(f.color), radius: 8),
                    title: Text(f.name),
                    subtitle: Text(f.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(
                      tooltip: 'Abo entfernen',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        store.feeds = store.feeds.where((x) => x.url != f.url).toList();
                        store.refreshFeeds();
                      },
                    ),
                  ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _addFeed(context),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Kalender abonnieren'),
                    ),
                    const SizedBox(width: 12),
                    if (store.feeds.isNotEmpty)
                      TextButton(onPressed: store.refreshing ? null : store.refreshFeeds, child: const Text('Jetzt aktualisieren')),
                  ],
                ),
                if (store.feedError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(store.feedError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
                  ),
              ]),
              section('Benachrichtigungen', [
                Text(
                  'Am Handy kommen Erinnerungen auch bei geschlossener App. Am PC erscheinen sie, solange die App läuft.',
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => AppScope.remindersOf(context).showNow('Test', 'So sehen deine Erinnerungen aus.'),
                    icon: const Icon(Icons.notifications_outlined, size: 18),
                    label: const Text('Test-Benachrichtigung senden'),
                  ),
                ),
              ]),
              section('Daten', [
                Text('Alle Ideen und Dateien liegen in diesem Ordner:', style: TextStyle(fontSize: 13, color: p.muted)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: SelectableText(store.root.path, style: TextStyle(fontSize: 13, color: p.ink))),
                    IconButton(
                      tooltip: 'Pfad kopieren',
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: () => Clipboard.setData(ClipboardData(text: store.root.path)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Der Abgleich mit Dropbox folgt im nächsten Schritt.', style: TextStyle(fontSize: 13, color: p.muted)),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addFeed(BuildContext context) async {
    final store = AppScope.of(context);
    final name = TextEditingController(text: store.feeds.isEmpty ? 'Google Kalender' : '');
    final url = TextEditingController();
    var color = 0xFF0E7490;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final p = Palette.of(ctx);
          return AlertDialog(
            title: const Text('Kalender abonnieren'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
                  const SizedBox(height: 12),
                  TextField(
                    controller: url,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: 'iCal-Adresse (https://… .ics)'),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in categoryColors)
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => setState(() => color = c),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: p.category(c),
                              shape: BoxShape.circle,
                              border: Border.all(color: c == color ? p.ink : Colors.transparent, width: 3),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
              FilledButton(
                onPressed: () {
                  final u = url.text.trim();
                  if (u.isEmpty) return;
                  store.feeds = [
                    ...store.feeds,
                    IcsFeed(name: name.text.trim().isEmpty ? 'Kalender' : name.text.trim(), url: u, color: color),
                  ];
                  store.refreshFeeds();
                  Navigator.pop(ctx);
                },
                child: const Text('Hinzufügen'),
              ),
            ],
          );
        },
      ),
    );
  }
}
