import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../holidays.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import 'package:url_launcher/url_launcher.dart';
import '../linux_desktop.dart';
import 'data_actions.dart';
import 'board.dart' show pickTagColor, tagColorOf, TagColorDot;
import 'sync_widgets.dart';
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
              section('Tags', [const _TagSettings()]),
              section('Kalender', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Neue Ideen im Kalender zeigen'),
                  subtitle: const Text('Zeigt jede Idee an dem Tag, an dem sie angelegt wurde. '
                      'Mit Terminen verknüpfte Ideen siehst du immer beim Termin.'),
                  value: store.showIdeasInCalendar,
                  onChanged: (v) => store.showIdeasInCalendar = v,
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
              if (Platform.isAndroid)
                section('Schnell-Notiz', [
                  Text(
                    'Neue Ideen aus dem Startbildschirm-Widget „Neue Idee“ und aus „Teilen mit → Ideenablage“ landen in dieser Kategorie. '
                    'Das Widget fügst du hinzu, indem du lange auf eine freie Stelle des Startbildschirms drückst und „Widgets“ wählst.',
                    style: TextStyle(fontSize: 13, color: p.muted, height: 1.4),
                  ),
                  const SizedBox(height: 8),
                  DropdownButton<String>(
                    value: store.quickNoteCategoryId,
                    isExpanded: true,
                    items: [
                      for (final c in store.categories) DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (id) {
                      if (id != null) store.quickNoteCategoryId = id;
                    },
                  ),
                ]),
              if (Platform.isLinux) section('Mini-Kalender auf dem Desktop', [const _MiniCalendarSettings()]),
              section('Dropbox-Abgleich', [const DropboxSection()]),
              section('Backup und Export', [const BackupSection()]),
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

class DropboxSection extends StatefulWidget {
  const DropboxSection({super.key});

  @override
  State<DropboxSection> createState() => _DropboxSectionState();
}

class _DropboxSectionState extends State<DropboxSection> {
  final key = TextEditingController();
  bool busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (key.text.isEmpty) key.text = AppScope.of(context).sync.appKey;
  }

  @override
  void dispose() {
    key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final sync = AppScope.of(context).sync;
    if (key.text.trim().isEmpty) return;
    final url = sync.startConnect(key.text);
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!mounted) return;
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Code von Dropbox eintragen'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(opened
                  ? 'Im Browser hat sich Dropbox geöffnet. Melde dich an, erlaube den Zugriff und kopiere den angezeigten Code hierher.'
                  : 'Öffne diese Adresse im Browser, erlaube den Zugriff und kopiere den Code hierher:'),
              if (!opened) SelectableText(url.toString(), style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              TextField(controller: code, autofocus: true, decoration: const InputDecoration(labelText: 'Code')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Verbinden')),
        ],
      ),
    );
    if (ok != true || code.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      await sync.finishConnect(code.text);
      await sync.sync();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sync.lastError ?? 'Dropbox verbunden. ${sync.lastResult ?? ''}')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    final p = Palette.of(context);
    final muted = TextStyle(fontSize: 13, color: p.muted, height: 1.45);

    if (sync.connected) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Verbunden. ${syncStatusText(context)}.', style: TextStyle(fontSize: 14, color: p.ink)),
          const SizedBox(height: 10),
          const DropboxSpaceBar(),
          if (sync.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(sync.lastError!, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Automatisch abgleichen'),
            subtitle: const Text('Beim Start und kurz nach dem Schließen einer Idee oder eines Termins'),
            value: sync.autoSync,
            onChanged: (v) => sync.autoSync = v,
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: sync.syncing ? null : () => runSync(context, () {}),
                icon: const Icon(Icons.sync, size: 18),
                label: const Text('Jetzt synchronisieren'),
              ),
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Verbindung trennen?'),
                      content: const Text('Deine Daten bleiben auf diesem Gerät und in Dropbox erhalten.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
                        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Trennen')),
                      ],
                    ),
                  );
                  if (ok == true) await sync.disconnect();
                },
                child: const Text('Verbindung trennen'),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Einmalig nötig: Lege auf dropbox.com/developers/apps eine eigene kleine Dropbox-App an '
          '(„Scoped access“, „App folder“, beliebiger Name). Hake unter „Permissions“ files.content.read und '
          'files.content.write an und speichere. Kopiere dann den „App key“ hierher. '
          'Die Daten landen in Dropbox im Ordner Apps/<App-Name>.',
          style: muted,
        ),
        const SizedBox(height: 12),
        TextField(controller: key, decoration: const InputDecoration(labelText: 'App key')),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: busy ? null : _connect,
            icon: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.link, size: 18),
            label: const Text('Mit Dropbox verbinden'),
          ),
        ),
      ],
    );
  }
}

/// Mini-Kalender (Linux): öffnen und beim Anmelden automatisch starten.
class _MiniCalendarSettings extends StatefulWidget {
  const _MiniCalendarSettings();

  @override
  State<_MiniCalendarSettings> createState() => _MiniCalendarSettingsState();
}

class _MiniCalendarSettingsState extends State<_MiniCalendarSettings> {
  bool autostart = LinuxDesktop.autostart;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Ein kleines Fenster mit Monatsübersicht und deinen nächsten Terminen, das auf dem Desktop offen bleibt. '
          'Über das Menü (⋮) im Mini-Kalender machst du ihn auf dem Desktop fest: ohne Rahmen, hinter allen Fenstern '
          'und auf allen Arbeitsflächen. Verschieben: an der Monatszeile ziehen.',
          style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Beim Anmelden starten'),
          value: autostart,
          onChanged: (v) async {
            await LinuxDesktop.setAutostart(v);
            setState(() => autostart = LinuxDesktop.autostart);
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: LinuxDesktop.openMiniCalendar,
            icon: const Icon(Icons.calendar_view_month_outlined, size: 18),
            label: const Text('Mini-Kalender öffnen'),
          ),
        ),
        if (LinuxDesktop.softwareRendering) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.orange.withValues(alpha: .5)),
            ),
            child: Text(
              'Die App zeichnet gerade ohne Grafikkarte (Software-Zeichnen über „llvmpipe“). Das kostet viel '
              'Rechenleistung, vor allem beim Verschieben im Storyboard. Meist fehlt der passende Grafiktreiber '
              '(z. B. mesa bzw. nvidia-utils) oder er wird unter Wayland nicht gefunden.',
              style: TextStyle(fontSize: 13, color: p.ink, height: 1.45),
            ),
          ),
        ],
      ],
    );
  }
}

/// Zeigt, wie viel Dropbox-Speicher noch frei ist.
class DropboxSpaceBar extends StatefulWidget {
  const DropboxSpaceBar({super.key});

  @override
  State<DropboxSpaceBar> createState() => _DropboxSpaceBarState();
}

class _DropboxSpaceBarState extends State<DropboxSpaceBar> {
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Noch nie abgefragt (z. B. erster Start nach dem Update): einmal nachholen.
    final sync = AppScope.of(context).sync;
    if (!_asked && sync.space == null && sync.spaceError == null) {
      _asked = true;
      sync.refreshSpace();
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    final p = Palette.of(context);
    final s = sync.space;
    if (sync.spaceError != null) {
      return Text(
        '${sync.spaceError} Hake ihn auf dropbox.com/developers/apps bei deiner App unter „Permissions“ an, '
        'trenne dann hier die Verbindung und verbinde neu.',
        style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error, height: 1.45),
      );
    }
    final percent = s?.freePercent;
    if (s == null || percent == null) {
      return Text('Dropbox-Speicher wird abgefragt…', style: TextStyle(fontSize: 13, color: p.muted));
    }
    final usedShare = (s.used / s.allocated).clamp(0.0, 1.0);
    final color = percent < 5
        ? Theme.of(context).colorScheme.error
        : percent < 15
            ? Colors.orange
            : p.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.cloud_outlined, size: 16, color: p.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Dropbox: ${formatPercent(percent)} frei',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
              ),
            ),
            Text('${formatBytes(s.used)} von ${formatBytes(s.allocated)} belegt',
                style: TextStyle(fontSize: 13, color: p.muted)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: usedShare, minHeight: 8, color: color, backgroundColor: p.line),
        ),
      ],
    );
  }
}

/// „62 %“, bei weniger als 10 % mit einer Nachkommastelle („3,4 %“).
String formatPercent(double v) {
  final digits = v < 10 ? 1 : 0;
  return '${v.toStringAsFixed(digits).replaceAll('.', ',')} %';
}

/// Dateigröße lesbar in KB/MB/GB/TB (Basis 1024, wie Dropbox sie anzeigt).
String formatBytes(int bytes) {
  const units = ['Byte', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  final text = i == 0 || v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '${text.replaceAll('.', ',').replaceAll(RegExp(r',0$'), '')} ${units[i]}';
}

/// Liste aller Tags mit Umbenennen und Löschen (wirkt auf alle Ideen).
class _TagSettings extends StatelessWidget {
  const _TagSettings();

  Future<void> _rename(BuildContext context, String tag) async {
    final store = AppScope.of(context);
    final ctrl = TextEditingController(text: tag);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tag umbenennen'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Neuer Name'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Umbenennen')),
        ],
      ),
    );
    if (name != null) await store.renameTag(tag, name);
  }

  Future<void> _delete(BuildContext context, String tag, int count) async {
    final store = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Tag #$tag löschen?'),
        content: Text('Der Tag wird aus ${count == 1 ? 'einer Idee' : '$count Ideen'} entfernt. Die Ideen selbst bleiben erhalten.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok == true) await store.deleteTag(tag);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final tags = store.tagCounts;
    if (tags.isEmpty) {
      return Text('Noch keine Tags. Du vergibst sie in einer Idee unter dem Titel.',
          style: TextStyle(fontSize: 13, color: p.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Umbenennen oder Löschen wirkt auf alle Ideen mit diesem Tag. Ein Tipp auf den Farbpunkt wählt die Farbe.',
            style: TextStyle(fontSize: 13, color: p.muted)),
        const SizedBox(height: 8),
        for (final t in tags.entries)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: IconButton(
              tooltip: 'Farbe wählen',
              onPressed: () => pickTagColor(context, t.key),
              icon: TagColorDot(tag: t.key, size: 18),
            ),
            title: Text('#${t.key}', style: TextStyle(color: tagColorOf(context, t.key))),
            subtitle: Text(t.value == 1 ? '1 Idee' : '${t.value} Ideen'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: 'Umbenennen', icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _rename(context, t.key)),
                IconButton(
                    tooltip: 'Löschen', icon: const Icon(Icons.delete_outline, size: 18), onPressed: () => _delete(context, t.key, t.value)),
              ],
            ),
          ),
      ],
    );
  }
}
