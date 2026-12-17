import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../main.dart';
import '../store.dart';
import 'theme.dart';
import '../i18n.dart';

/// Wird beim Start gezeigt, wenn der Datenordner fehlt oder leer ist, obwohl die App hier schon benutzt
/// wurde (z. B. Ordner verschoben, gelöscht oder der Dokumente-Ordner heißt jetzt anders).
/// Statt still neu anzufangen, fragt die App: Ordner suchen oder neu anlegen.
class MissingFolderPage extends StatefulWidget {
  const MissingFolderPage({super.key});

  @override
  State<MissingFolderPage> createState() => _MissingFolderPageState();
}

class _MissingFolderPageState extends State<MissingFolderPage> {
  bool busy = false;
  String? error;

  Future<void> _search(AppStore store) async {
    final uri = await FilePicker.pickDirectory(dialogTitle: tr('Datenordner wählen'));
    if (uri == null || !mounted) return;
    final path = uri.toFilePath();
    if (!await AppStore.hasData(Directory(path))) {
      setState(() => error = tr('In diesem Ordner liegen keine Daten der Ideenablage. Gesucht ist der Ordner mit „categories“ und „entries“ darin.'));
      return;
    }
    await _run(() => store.resolveMissingFolder(path: path));
  }

  Future<void> _run(Future<void> Function() body) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await body();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final p = Palette.of(context);
    final connected = store.sync.connected;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.folder_off_outlined, color: p.accent, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(tr('Datenordner nicht gefunden'),
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: p.ink)),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  Text(tr('Hier sollten deine Ideen liegen, der Ordner fehlt aber oder ist leer:'),
                      style: TextStyle(color: p.ink)),
                  const SizedBox(height: 6),
                  SelectableText(store.root.path, style: TextStyle(color: p.muted, fontFamily: 'monospace')),
                  const SizedBox(height: 14),
                  Text(
                    connected
                        ? tr('Wurde er verschoben, such ihn. Sonst lege ihn neu an: Dann kommt alles aus Dropbox zurück, dort wird nichts gelöscht.')
                        : tr('Wurde er verschoben, such ihn. Sonst lege ihn neu an, dann startet die App leer.'),
                    style: TextStyle(color: p.ink),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    children: [
                      if (!Platform.isAndroid)
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => _search(store),
                          icon: const Icon(Icons.search),
                          label: Text(tr('Ordner suchen …')),
                        ),
                      FilledButton.icon(
                        onPressed: busy ? null : () => _run(store.resolveMissingFolder),
                        icon: busy
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(connected ? Icons.cloud_download_outlined : Icons.create_new_folder_outlined),
                        label: Text(connected ? tr('Neu aus Dropbox laden') : tr('Neu anfangen')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
