import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../holiday_region.dart';
import '../holidays.dart';
import '../main.dart';
import '../models.dart';
import '../store.dart';
import '../sync/sync_service.dart' show SyncLogEntry;
import 'package:url_launcher/url_launcher.dart';
import '../calendar_file.dart';
import '../kde_calendar.dart';
import '../desktop.dart';
import '../linux_desktop.dart';
import 'data_actions.dart';
import 'encryption_settings.dart';
import 'ics_import.dart';
import 'board.dart' show pickTagColor, tagColorOf, TagColorDot;
import 'calendar.dart' show reminderOptions;
import 'sync_widgets.dart';
import 'theme.dart';
import 'type_settings.dart';
import 'worlds_ui.dart';
import 'update_ui.dart';
import 'view_memory.dart';
import '../errors.dart';
import '../i18n.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.onBack});

  /// Handy: Pfeil zurück neben dem Titel (die Einstellungen stehen dort nicht in der Leiste unten).
  final VoidCallback? onBack;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final memory = ViewMemory.of(store);
    final side = narrow ? 12.0 : 32.0;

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

    final sections = switch (memory.settings) {
      SettingsGroup.general => [
          section(tr('Sprache'), [const _LanguageSettings()]),
          section(tr('Darstellung'), [
            SegmentedButton<ThemeModeSetting>(
              segments: [
                ButtonSegment(value: ThemeModeSetting.system, label: Text(tr('System')), icon: Icon(Icons.brightness_auto_outlined)),
                ButtonSegment(value: ThemeModeSetting.light, label: Text(tr('Hell')), icon: Icon(Icons.light_mode_outlined)),
                ButtonSegment(value: ThemeModeSetting.dark, label: Text(tr('Dunkel')), icon: Icon(Icons.dark_mode_outlined)),
              ],
              selected: {store.themeMode},
              onSelectionChanged: (s) => store.themeMode = s.first,
            ),
          ]),
          if (Platform.isLinux) section(tr('Grafik'), [const _RendererSettings()]),
          section(tr('Updates'), [const UpdateSettings()]),
        ],
      SettingsGroup.ideas => [
          section(tr('Tags'), [const _TagSettings()]),
          section(tr('Ideen-Typen'), [const TypeSettings()]),
          section(tr('Storyboard'), [
            Text(tr('Qualität beim Bewegen'), style: TextStyle(fontSize: 14, color: p.ink)),
            const SizedBox(height: 4),
            Text(tr('Beim Verschieben und Zoomen wird ein Bild des Boards bewegt. Schärfer braucht mehr Leistung.'),
                style: TextStyle(fontSize: 13, color: p.muted)),
            const SizedBox(height: 8),
            SegmentedButton<BoardQuality>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: BoardQuality.fast, label: Text(tr('Schnell'))),
                ButtonSegment(value: BoardQuality.normal, label: Text(tr('Normal'))),
                ButtonSegment(value: BoardQuality.sharp, label: Text(tr('Scharf'))),
              ],
              selected: {store.boardQuality},
              onSelectionChanged: (s) => store.boardQuality = s.first,
            ),
          ]),
          if (Platform.isAndroid)
            section(tr('Schnell-Notiz'), [
              Text(
                tr('Ideen aus dem Widget „Neue Idee“ und aus „Teilen mit“ landen hier. Widget hinzufügen: Startbildschirm lange drücken → „Widgets“.'),
                style: TextStyle(fontSize: 13, color: p.muted, height: 1.4),
              ),
              const SizedBox(height: 8),
              DropdownButton<String>(
                value: store.quickNoteCategoryId,
                isExpanded: true,
                items: [
                  for (final c in store.allCategories) DropdownMenuItem(value: c.id, child: Text(categoryLabel(store, c))),
                ],
                onChanged: (id) {
                  if (id != null) store.quickNoteCategoryId = id;
                },
              ),
            ]),
        ],
      SettingsGroup.calendar => [
          section(tr('Kalender'), [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Neue Ideen im Kalender zeigen')),
              subtitle: Text(tr('Zeigt jede Idee am Tag, an dem sie angelegt wurde.')),
              value: store.showIdeasInCalendar,
              onChanged: (v) => store.showIdeasInCalendar = v,
            ),
            if (CalendarFile.offered(store))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Eigene Termine im KDE-Kalender')),
                subtitle: Text(tr('Hält eine Kalenderdatei aktuell, die KDE mitliest. Nur zum Ansehen, ohne Erinnerungen.')),
                value: store.calendarFile,
                onChanged: (v) => _kdeCalendar(context, v),
              ),
            if (CalendarFile.offered(store) && store.calendarFile) ...[
              const SizedBox(height: 4),
              Text(
                tr('Fehlt er dort: in KOrganizer oder Merkuro einen Kalender hinzufügen, „ICal-Kalenderdatei“ wählen und diesen Pfad einfügen.'),
                style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
              ),
              Row(
                children: [
                  Expanded(child: SelectableText(CalendarFile.of(store).path, style: TextStyle(fontSize: 13, color: p.ink))),
                  IconButton(
                    tooltip: tr('Pfad kopieren'),
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () => Clipboard.setData(ClipboardData(text: CalendarFile.of(store).path)),
                  ),
                ],
              ),
            ],
          ]),
          section(tr('Abonnierte Kalender'), [
            Text(
              tr('Z. B. Google Kalender (nur lesen): am PC unter Einstellungen → dein Kalender → „Geheime Adresse im iCal-Format“ kopieren.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
            ),
            const SizedBox(height: 12),
            for (final f in store.feeds)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(backgroundColor: p.category(f.color), radius: 8),
                title: Text(f.name),
                subtitle: Text(f.reminderMinutes == null ? f.url : '${reminderOptions[f.reminderMinutes] ?? ''} · ${f.url}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PopupMenuButton<int>(
                      tooltip: tr('Erinnerung für alle Termine (dieses Gerät)'),
                      icon: Icon(f.reminderMinutes == null ? Icons.notifications_none : Icons.notifications_active_outlined,
                          color: f.reminderMinutes == null ? null : p.reminder),
                      initialValue: f.reminderMinutes ?? -1,
                      onSelected: (v) => store.feeds = [
                        for (final x in store.feeds) x.url == f.url ? (x..reminderMinutes = v < 0 ? null : v) : x,
                      ],
                      itemBuilder: (_) => [
                        for (final o in reminderOptions.entries) PopupMenuItem(value: o.key ?? -1, child: Text(o.value)),
                      ],
                    ),
                    IconButton(
                      tooltip: tr('Abo entfernen'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        store.feeds = store.feeds.where((x) => x.url != f.url).toList();
                        store.refreshFeeds();
                      },
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => _addFeed(context),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Kalender abonnieren')),
                ),
                const SizedBox(width: 12),
                if (store.feeds.isNotEmpty)
                  TextButton(onPressed: store.refreshing ? null : store.refreshFeeds, child: Text(tr('Jetzt aktualisieren'))),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              tr('Nur eine .ics-Datei (z. B. Abfuhrkalender)? Importieren: Die Termine werden eigene Termine, kommen auf alle Geräte und können erinnern.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => importIcsFile(context),
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: Text(tr('.ics-Datei importieren')),
            ),
            for (final imp in store.icsImports.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.event_note_outlined, color: p.muted),
                title: Text(imp.key ?? tr('Früher importiert (ohne Dateinamen)')),
                subtitle: Text(countLabel(imp.value, tr('1 Termin'), tr('{n} Termine'))),
                trailing: IconButton(
                  tooltip: tr('Importierte Termine löschen'),
                  icon: const Icon(Icons.close),
                  onPressed: () => deleteIcsImportFlow(context, imp.key, imp.value),
                ),
              ),
            if (store.feedError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(store.feedError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
              ),
          ]),
          section(tr('Feiertage'), [const _HolidaySettings()]),
          section(tr('Benachrichtigungen'), [
            Text(
              tr('Handy und Windows: auch bei geschlossener App. Linux: solange App oder Mini-Kalender läuft.'),
              style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => AppScope.remindersOf(context).showNow(tr('Test'), tr('So sehen deine Erinnerungen aus.')),
                  icon: const Icon(Icons.notifications_outlined, size: 18),
                  label: Text(tr('Test-Benachrichtigung senden')),
                ),
                if (AppScope.remindersOf(context).systemPlans)
                  OutlinedButton.icon(
                    onPressed: () => _scheduleTest(context),
                    icon: const Icon(Icons.schedule, size: 18),
                    label: Text(tr('Test in 1 Minute')),
                  ),
              ],
            ),
          ]),
          if (Desktop.hasMiniCalendar) section(tr('Mini-Kalender auf dem Desktop'), [const _MiniCalendarSettings()]),
        ],
      SettingsGroup.data => [
          section(tr('Dropbox-Abgleich'), [const DropboxSection()]),
          if (store.sync.connected) section(tr('Verschlüsselung'), [const EncryptionSettings()]),
          section(tr('Backup und Export'), [const BackupSection()]),
          section(tr('Daten'), [
            Text(tr('Alle Ideen und Dateien liegen in diesem Ordner:'), style: TextStyle(fontSize: 13, color: p.muted)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: SelectableText(store.root.path, style: TextStyle(fontSize: 13, color: p.ink))),
                IconButton(
                  tooltip: tr('Pfad kopieren'),
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () => Clipboard.setData(ClipboardData(text: store.root.path)),
                ),
              ],
            ),
          ]),
        ],
    };

    return Scaffold(
      backgroundColor: p.ground,
      body: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(side, narrow ? 16 : 28, side, 0),
                child: Row(
                  children: [
                    if (widget.onBack != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: IconButton(tooltip: tr('Zurück'), onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
                      ),
                    Text(tr('Einstellungen'), style: TextStyle(fontSize: narrow ? 24 : 30, fontWeight: FontWeight.w700, color: p.ink)),
                  ],
                ),
              ),
              SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: side, vertical: 8),
                  children: [
                    for (final (g, icon, label) in [
                      (SettingsGroup.general, Icons.tune, tr('Allgemein')),
                      (SettingsGroup.ideas, Icons.lightbulb_outline, tr('Ideen')),
                      (SettingsGroup.calendar, Icons.calendar_month_outlined, tr('Kalender')),
                      (SettingsGroup.data, Icons.cloud_outlined, tr('Abgleich und Backup')),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          avatar: Icon(icon, size: 16),
                          label: Text(label),
                          selected: memory.settings == g,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => memory.settings = g),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey(memory.settings),
                  padding: EdgeInsets.fromLTRB(side, 4, side, 32),
                  children: sections,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _scheduleTest(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await AppScope.remindersOf(context).scheduleTest(tr('Test'), tr('So sehen deine Erinnerungen aus.'));
    messenger.showSnackBar(SnackBar(
      content: Text(ok ? tr('Kommt in 1 Minute. Zum Testen die App jetzt schließen.') : tr('Das System hat die Erinnerung nicht angenommen.')),
      duration: const Duration(seconds: 6),
    ));
  }

  /// Kalenderdatei ein- oder ausschalten und in KDE gleich mit ein- oder austragen.
  Future<void> _kdeCalendar(BuildContext context, bool on) async {
    final store = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final path = CalendarFile.of(store).path;
    store.calendarFile = on;
    if (!on) return KdeCalendar.remove(path);
    final ok = await KdeCalendar.add(path, tr('Ideenablage'));
    messenger.showSnackBar(SnackBar(
      content: Text(ok ? tr('Deine Termine stehen jetzt im KDE-Kalender.') : tr('KDE-Kalender nicht erreichbar, bitte von Hand eintragen.')),
    ));
  }

  Future<void> _addFeed(BuildContext context) async {
    final store = AppScope.of(context);
    final name = TextEditingController(text: store.feeds.isEmpty ? tr('Google Kalender') : '');
    final url = TextEditingController();
    var color = 0xFF0E7490;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final p = Palette.of(ctx);
          return AlertDialog(
            title: Text(tr('Kalender abonnieren')),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(controller: name, decoration: InputDecoration(labelText: tr('Name'))),
                  const SizedBox(height: 12),
                  TextField(
                    controller: url,
                    autofocus: true,
                    decoration: InputDecoration(labelText: tr('iCal-Adresse (https://… .ics)')),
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
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
              FilledButton(
                onPressed: () {
                  final u = url.text.trim();
                  if (u.isEmpty) return;
                  store.feeds = [
                    ...store.feeds,
                    IcsFeed(name: name.text.trim().isEmpty ? tr('Kalender') : name.text.trim(), url: u, color: color),
                  ];
                  store.refreshFeeds();
                  Navigator.pop(ctx);
                },
                child: Text(tr('Hinzufügen')),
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

  /// true = nur Dropbox übernehmen, false = zusammenführen.
  Future<bool?> _askFirstSync() => showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: Text(tr('Dropbox hat schon Daten')),
          content: SizedBox(
            width: 440,
            child: Text(tr(
                'Dieses Gerät hat auch eigene Ideen oder Termine. Was soll gelten?\n\n„Zusammenführen“ behält beides. Gleiche Ideen von zwei Geräten gibt es dann doppelt.\n\n„Nur Dropbox“ übernimmt den Stand aus Dropbox. Die Daten dieses Geräts kommen vorher in ein Backup (Einstellungen → Backup und Export).')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Zusammenführen'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Nur Dropbox'))),
          ],
        ),
      );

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
        title: Text(tr('Code von Dropbox eintragen')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(opened
                  ? tr('Dropbox ist im Browser offen. Anmelden, Zugriff erlauben, Code hier einfügen.')
                  : tr('Adresse im Browser öffnen, Zugriff erlauben, Code hier einfügen:')),
              if (!opened) SelectableText(url.toString(), style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              TextField(controller: code, autofocus: true, decoration: InputDecoration(labelText: tr('Code'))),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Verbinden'))),
        ],
      ),
    );
    if (ok != true || code.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      await sync.finishConnect(code.text);
      if (!mounted) return;
      final store = AppScope.of(context);
      // Haben Gerät und Dropbox beide schon Inhalte, einmal fragen, was gelten soll.
      final ask = store.hasOwnContent && await sync.dropboxHasContent();
      final onlyDropbox = ask && mounted && await _askFirstSync() == true;
      if (onlyDropbox) {
        await store.replaceWithDropbox();
      } else {
        await sync.sync();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sync.lastError ?? tr('Dropbox verbunden. {0}', {'0': sync.lastResult ?? ''}))));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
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
          Text(tr('Verbunden. {0}.', {'0': syncStatusText(context)}), style: TextStyle(fontSize: 14, color: p.ink)),
          const SizedBox(height: 10),
          const DropboxSpaceBar(),
          if (sync.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(sync.lastError!, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Automatisch abgleichen')),
            subtitle: Text(tr('Beim Start und kurz nach dem Schließen einer Idee oder eines Termins')),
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
                label: Text(tr('Jetzt synchronisieren')),
              ),
              TextButton(onPressed: () => showSyncLog(context), child: Text(tr('Protokoll'))),
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text(tr('Verbindung trennen?')),
                      content: Text(tr('Deine Daten bleiben auf diesem Gerät und in Dropbox erhalten.')),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
                        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Trennen'))),
                      ],
                    ),
                  );
                  if (ok == true) await sync.disconnect();
                },
                child: Text(tr('Verbindung trennen')),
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
          tr('Einmalig: Auf dropbox.com/developers/apps eine App anlegen („Scoped access“, „App folder“). Unter „Permissions“ files.content.read und files.content.write anhaken, dann den „App key“ hier einfügen.'),
          style: muted,
        ),
        const SizedBox(height: 12),
        TextField(controller: key, decoration: InputDecoration(labelText: tr('App key'))),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: busy ? null : _connect,
            icon: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.link, size: 18),
            label: Text(tr('Mit Dropbox verbinden')),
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
  bool autostart = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await Desktop.getAutostart();
    if (mounted) setState(() => autostart = a);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('Monat und nächste Termine als kleines Fenster auf dem Desktop. Über ⋮ festmachen, an der Monatszeile verschieben.'),
          style: TextStyle(fontSize: 13, color: p.muted, height: 1.45),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Beim Anmelden starten')),
          value: autostart,
          onChanged: (v) async {
            await Desktop.setAutostart(v);
            await _load();
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: Desktop.openMiniCalendar,
            icon: const Icon(Icons.calendar_view_month_outlined, size: 18),
            label: Text(tr('Mini-Kalender öffnen')),
          ),
        ),
        if (Desktop.softwareRendering) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.orange.withValues(alpha: .5)),
            ),
            child: Text(
              tr('Die App zeichnet ohne Grafikkarte („llvmpipe“) und braucht viel Rechenleistung. Meist fehlt ein Grafiktreiber (z. B. mesa oder nvidia-utils).'),
              style: TextStyle(fontSize: 13, color: p.ink, height: 1.45),
            ),
          ),
        ],
      ],
    );
  }
}

/// Die letzten Abgleiche dieses Geräts: wann, wie lange, was hoch- und heruntergeladen wurde.
Future<void> showSyncLog(BuildContext context) {
  final log = AppScope.of(context).sync.log;
  final p = Palette.of(context);
  final fmt = DateFormat(tr('d. MMM, HH:mm:ss'), I18n.locale);
  String line(SyncLogEntry e) {
    if (e.error != null) return e.error!;
    final parts = <String>[
      if (e.uploaded > 0) tr('{0} hochgeladen', {'0': e.uploaded}),
      if (e.downloaded > 0) tr('{0} heruntergeladen', {'0': e.downloaded}),
      if (e.deleted > 0) tr('{0} gelöscht', {'0': e.deleted}),
      if (e.conflicts > 0) tr('{0} Konflikte', {'0': e.conflicts}),
    ];
    return parts.isEmpty ? tr('Alles aktuell') : parts.join(', ');
  }

  return showDialog(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Sync-Protokoll')),
      content: SizedBox(
        width: 460,
        child: log.isEmpty
            ? Text(tr('Noch keine Abgleiche.'), style: TextStyle(color: p.muted))
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final e in log)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(e.ok ? Icons.check_circle_outline : Icons.error_outline,
                          size: 20, color: e.ok ? p.muted : Theme.of(c).colorScheme.error),
                      title: Text(line(e), maxLines: 3, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${fmt.format(e.at)} · ${tr('{0} s', {'0': _decimal(e.seconds.toStringAsFixed(1))})}'),
                    ),
                ],
              ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Schließen')))],
    ),
  );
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
      final scope = sync.spaceError!.contains('account_info.read');
      return Text(
        scope
            ? tr('{0} Auf dropbox.com/developers/apps unter „Permissions“ anhaken, dann hier trennen und neu verbinden.', {'0': sync.spaceError})
            : tr('{0} Neuer Versuch beim nächsten Abgleich.', {'0': sync.spaceError}),
        style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error, height: 1.45),
      );
    }
    final percent = s?.freePercent;
    if (s == null || percent == null) {
      return Text(tr('Dropbox-Speicher wird abgefragt…'), style: TextStyle(fontSize: 13, color: p.muted));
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
                tr('Dropbox: {0} frei', {'0': formatPercent(percent)}),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.ink),
              ),
            ),
            Text(tr('{0} von {1} belegt', {'0': formatBytes(s.used), '1': formatBytes(s.allocated)}),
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
  // Über 99 % abrunden, damit „fast alles frei“ nicht als „100 %“ erscheint.
  final digits = v < 10 || (v > 99 && v < 100) ? 1 : 0;
  final shown = digits == 1 && v > 99 ? (v * 10).floorToDouble() / 10 : v;
  final text = _decimal(shown.toStringAsFixed(digits));
  return I18n.lang == 'de' ? '$text %' : '$text%';
}

/// Dezimalzeichen der eingestellten Sprache (Deutsch: Komma, Englisch: Punkt).
String _decimal(String s) => I18n.lang == 'de' ? s.replaceAll('.', ',') : s;

/// Dateigröße lesbar in KB/MB/GB/TB (Basis 1024, wie Dropbox sie anzeigt).
String formatBytes(int bytes) {
  final units = [tr('Byte'), 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  final text = i == 0 || v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '${_decimal(text.replaceAll(RegExp(r'\.0$'), ''))} ${units[i]}';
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
        title: Text(tr('Tag umbenennen')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Neuer Name')),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: Text(tr('Umbenennen'))),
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
        title: Text(tr('Tag #{tag} löschen?', {'tag': tag})),
        content: Text(tr('Der Tag wird aus {0} entfernt. Die Ideen selbst bleiben erhalten.', {'0': count == 1 ? tr('einer Idee') : tr('{n} Ideen', {'n': count})})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Löschen'))),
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
      return Text(tr('Noch keine Tags. Vergeben kannst du sie in einer Idee.'),
          style: TextStyle(fontSize: 13, color: p.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Wirkt auf alle Ideen mit diesem Tag. Farbpunkt antippen wählt die Farbe.'),
            style: TextStyle(fontSize: 13, color: p.muted)),
        const SizedBox(height: 8),
        for (final t in tags.entries)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: IconButton(
              tooltip: tr('Farbe wählen'),
              onPressed: () => pickTagColor(context, t.key),
              icon: TagColorDot(tag: t.key, size: 18),
            ),
            title: Text('#${t.key}', style: TextStyle(color: tagColorOf(context, t.key))),
            subtitle: Text(t.value == 1 ? tr('1 Idee') : tr('{0} Ideen', {'0': t.value})),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: tr('Umbenennen'), icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _rename(context, t.key)),
                IconButton(
                    tooltip: tr('Löschen'), icon: const Icon(Icons.delete_outline, size: 18), onPressed: () => _delete(context, t.key, t.value)),
              ],
            ),
          ),
      ],
    );
  }
}


class _LanguageSettings extends StatefulWidget {
  const _LanguageSettings();

  @override
  State<_LanguageSettings> createState() => _LanguageSettingsState();
}

class _LanguageSettingsState extends State<_LanguageSettings> {
  bool _changed = false;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final current = store.prefs.getString('language') ?? 'system';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: current,
          items: [
            DropdownMenuItem(value: 'system', child: Text(tr('Wie das System'))),
            for (final e in I18n.languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) async {
            if (v == null) return;
            if (v == 'system') {
              await store.prefs.remove('language');
            } else {
              await store.prefs.setString('language', v);
            }
            setState(() => _changed = true);
          },
        ),
        if (_changed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(tr('Gilt nach dem nächsten Start der App.'), style: TextStyle(fontSize: 13, color: p.muted)),
          ),
      ],
    );
  }
}

/// Grafik-Ausgabe am Linux-PC (ab 1.24.0): Impeller oder Skia, gilt nach Neustart.
class _RendererSettings extends StatefulWidget {
  const _RendererSettings();

  @override
  State<_RendererSettings> createState() => _RendererSettingsState();
}

class _RendererSettingsState extends State<_RendererSettings> {
  late String _value = LinuxDesktop.renderer;
  bool _changed = false;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _value,
          items: [
            DropdownMenuItem(value: 'impeller', child: Text(tr('Impeller (Standard)'))),
            DropdownMenuItem(value: 'skia', child: Text(tr('Skia (sparsamer ohne Grafikkarte)'))),
          ],
          onChanged: (v) async {
            if (v == null) return;
            await LinuxDesktop.setRenderer(v);
            setState(() {
              _value = v;
              _changed = true;
            });
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
              _changed
                  ? tr('Gilt nach dem nächsten Start der App.')
                  : tr('Wird das Fenster schwarz, die andere Ausgabe wählen.'),
              style: TextStyle(fontSize: 13, color: p.muted)),
        ),
      ],
    );
  }
}

class _HolidaySettings extends StatelessWidget {
  const _HolidaySettings();

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final r = store.holidayRegion;
    final muted = TextStyle(fontSize: 13, color: p.muted);
    final countryValue = switch (r.kind) { 'DE' => 'DE', 'US' => 'US', 'OH' => 'OH', _ => 'none' };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: countryValue,
          decoration: InputDecoration(labelText: tr('Land')),
          items: [
            DropdownMenuItem(value: 'DE', child: Text(tr('Deutschland'))),
            DropdownMenuItem(value: 'US', child: Text(tr('USA'))),
            DropdownMenuItem(
                value: 'OH', child: Text(r.kind == 'OH' ? tr('Weitere: {0}', {'0': r.country}) : tr('Weitere Länder …'))),
            DropdownMenuItem(value: 'none', child: Text(tr('Keine Feiertage'))),
          ],
          onChanged: (v) async {
            switch (v) {
              case 'DE':
                store.holidayRegion = HolidayRegion.parse('DE-NW');
              case 'US':
                store.holidayRegion = HolidayRegion.parse('US');
              case 'none':
                store.holidayRegion = HolidayRegion.parse('none');
              case 'OH':
                final picked = await _pickPlace(context, tr('Land wählen'), () => store.openHolidays.countries(I18n.lang));
                if (picked != null) store.holidayRegion = HolidayRegion.parse('OH:${picked.code}');
            }
          },
        ),
        if (r.kind == 'DE') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: r.subdivision,
            decoration: InputDecoration(labelText: tr('Bundesland')),
            items: [
              for (final e in bundeslaender.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) {
              if (v != null) store.holidayRegion = HolidayRegion.parse('DE-$v');
            },
          ),
        ],
        if (r.kind == 'OH') ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.place_outlined, size: 18),
              label: Text(r.subdivision.isEmpty ? tr('Region wählen (optional)') : tr('Region: {0}', {'0': r.subdivision})),
              onPressed: () async {
                final picked = await _pickPlace(
                    context, tr('Region wählen'), () => store.openHolidays.subdivisions(r.country, I18n.lang),
                    allowNone: true);
                if (picked != null) {
                  store.holidayRegion = HolidayRegion.parse(
                      picked.code.isEmpty ? 'OH:${r.country}' : 'OH:${r.country}:${picked.code}');
                }
              },
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          r.isOnline ? tr('Von OpenHolidays, einmal im Jahr geladen.') : tr('Werden offline berechnet.'),
          style: muted,
        ),
        if (store.holidayError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(store.holidayError!, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
          ),
      ],
    );
  }
}

/// Auswahlliste für Länder oder Regionen aus OpenHolidays, mit Suche.
Future<OhPlace?> _pickPlace(BuildContext context, String title, Future<List<OhPlace>> Function() load,
    {bool allowNone = false}) {
  return showDialog<OhPlace>(
    context: context,
    builder: (ctx) {
      final future = load();
      var query = '';
      return StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 380,
            height: 420,
            child: FutureBuilder<List<OhPlace>>(
              future: future,
              builder: (ctx, snap) {
                if (snap.hasError) return Text(tr('Konnte die Liste nicht laden. Bist du online?'));
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final q = query.toLowerCase();
                final list = snap.data!
                    .where((x) => q.isEmpty || x.name.toLowerCase().contains(q) || x.code.toLowerCase().contains(q))
                    .toList();
                return Column(
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Suchen …')),
                      onChanged: (v) => setState(() => query = v),
                    ),
                    Expanded(
                      child: ListView(
                        children: [
                          if (allowNone)
                            ListTile(title: Text(tr('Ganzes Land')), onTap: () => Navigator.pop(ctx, OhPlace('', ''))),
                          for (final x in list)
                            ListTile(title: Text(x.name), subtitle: Text(x.code), onTap: () => Navigator.pop(ctx, x)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen')))],
        ),
      );
    },
  );
}
