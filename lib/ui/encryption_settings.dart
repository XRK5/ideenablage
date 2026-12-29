import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../errors.dart';
import '../i18n.dart';
import '../main.dart';
import '../sync/crypto.dart';
import 'theme.dart';

/// Einstellungen „Verschlüsselung“: nur die Dropbox-Kopie wird verschlüsselt.
class EncryptionSettings extends StatefulWidget {
  const EncryptionSettings({super.key});

  @override
  State<EncryptionSettings> createState() => _EncryptionSettingsState();
}

class _EncryptionSettingsState extends State<EncryptionSettings> {
  bool busy = false;

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() body) async {
    setState(() => busy = true);
    try {
      await body();
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _enable() async {
    final sync = AppScope.of(context).sync;
    final pw = await _askNewPassword(
      context,
      title: tr('Verschlüsselung einschalten'),
      intro: tr('Danach ist die Dropbox-Kopie ohne Passwort nicht lesbar. Auf den Geräten bleibt alles wie gewohnt.\n\nAlle Geräte brauchen Version 1.12 oder neuer. Ältere gleichen nicht mehr ab.'),
    );
    if (pw == null || !mounted) return;
    final code = newRecoveryCode();
    final ok = await _showRecoveryCode(context, code);
    if (ok != true || !mounted) return;
    await _run(() async {
      await sync.enableEncryption(pw, code);
      _snack(sync.lastError ?? tr('Verschlüsselt. {0}', {'0': sync.lastResult ?? ''}));
    });
  }

  Future<void> _unlock() async {
    final sync = AppScope.of(context).sync;
    final pw = await _askPassword(context, tr('Passwort eingeben'));
    if (pw == null) return;
    await _run(() async {
      if (!await sync.unlock(pw)) {
        _snack(tr('Falsches Passwort.'));
      } else {
        _snack(sync.lastError ?? tr('Entsperrt. {0}', {'0': sync.lastResult ?? ''}));
      }
    });
  }

  Future<void> _recover() async {
    final sync = AppScope.of(context).sync;
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Wiederherstellungs-Code')),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: code,
            autofocus: true,
            decoration: InputDecoration(labelText: tr('Code'), hintText: 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Weiter'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final pw = await _askNewPassword(context, title: tr('Neues Passwort'));
    if (pw == null) return;
    await _run(() async {
      if (!await sync.recover(code.text, pw)) {
        _snack(tr('Code passt nicht.'));
      } else {
        _snack(tr('Neues Passwort gesetzt. Gilt für alle Geräte.'));
      }
    });
  }

  Future<void> _change() async {
    final sync = AppScope.of(context).sync;
    final pw = await _askNewPassword(context,
        title: tr('Passwort ändern'), intro: tr('Gilt für alle Geräte. Der Wiederherstellungs-Code bleibt gültig.'));
    if (pw == null) return;
    await _run(() async {
      await sync.changePassword(pw);
      _snack(tr('Passwort geändert.'));
    });
  }

  Future<void> _disable() async {
    final sync = AppScope.of(context).sync;
    final pw = await _askPassword(context, tr('Verschlüsselung ausschalten'),
        intro: tr('Die Dropbox-Kopie wird wieder lesbar hochgeladen. Zur Bestätigung das Passwort eingeben.'));
    if (pw == null) return;
    await _run(() async {
      if (!await sync.checkPassword(pw)) {
        _snack(tr('Falsches Passwort.'));
        return;
      }
      await sync.disableEncryption();
      _snack(sync.lastError ?? tr('Verschlüsselung aus.'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    final p = Palette.of(context);
    final muted = TextStyle(fontSize: 13, color: p.muted, height: 1.45);
    final working = busy || sync.cryptBusy;

    final String text;
    final List<Widget> buttons;
    if (sync.needsPassword) {
      text = tr('Die Dropbox-Daten sind verschlüsselt. Gib das Passwort ein, damit dieses Gerät abgleicht.');
      buttons = [
        FilledButton.icon(onPressed: working ? null : _unlock, icon: const Icon(Icons.lock_open, size: 18), label: Text(tr('Entsperren'))),
        TextButton(onPressed: working ? null : _recover, child: Text(tr('Passwort vergessen?'))),
      ];
    } else if (sync.encrypted) {
      text = tr('An. Ohne Passwort ist die Dropbox-Kopie nicht lesbar.');
      buttons = [
        OutlinedButton(onPressed: working ? null : _change, child: Text(tr('Passwort ändern'))),
        TextButton(onPressed: working ? null : _disable, child: Text(tr('Ausschalten'))),
      ];
    } else {
      text = tr('Aus. Wer Zugriff auf deine Dropbox hat, kann deine Ideen lesen.');
      buttons = [
        FilledButton.icon(onPressed: working ? null : _enable, icon: const Icon(Icons.lock_outline, size: 18), label: Text(tr('Einschalten'))),
      ];
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(sync.encrypted ? Icons.lock : Icons.lock_open_outlined, size: 18, color: sync.encrypted ? p.ink : p.muted),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(fontSize: 14, color: p.ink))),
          ],
        ),
        const SizedBox(height: 6),
        Text(tr('Auf den Geräten bleiben die Daten unverschlüsselt.'), style: muted),
        const SizedBox(height: 12),
        if (working)
          Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(child: Text(tr('Einen Moment, die Dropbox-Kopie wird umgestellt…'), style: muted)),
          ])
        else
          Wrap(spacing: 12, runSpacing: 8, children: buttons),
      ],
    );
  }
}

/// Passwort zweimal abfragen (mindestens 8 Zeichen).
Future<String?> _askNewPassword(BuildContext context, {required String title, String? intro}) {
  final a = TextEditingController();
  final b = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) {
        void submit() {
          if (a.text.length < 8) {
            setState(() => error = tr('Mindestens 8 Zeichen.'));
          } else if (a.text != b.text) {
            setState(() => error = tr('Die Passwörter sind verschieden.'));
          } else {
            Navigator.pop(c, a.text);
          }
        }

        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (intro != null) ...[Text(intro), const SizedBox(height: 12)],
                TextField(controller: a, obscureText: true, autofocus: true, decoration: InputDecoration(labelText: tr('Passwort'))),
                const SizedBox(height: 8),
                TextField(
                  controller: b,
                  obscureText: true,
                  decoration: InputDecoration(labelText: tr('Passwort wiederholen'), errorText: error),
                  onSubmitted: (_) => submit(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: submit, child: Text(tr('Weiter'))),
          ],
        );
      },
    ),
  );
}

Future<String?> _askPassword(BuildContext context, String title, {String? intro}) {
  final a = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (intro != null) ...[Text(intro), const SizedBox(height: 12)],
            TextField(
              controller: a,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Passwort')),
              onSubmitted: (_) => Navigator.pop(c, a.text),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(c, a.text), child: Text(tr('OK'))),
      ],
    ),
  );
}

/// Zeigt den Wiederherstellungs-Code. Weiter erst, wenn „Notiert“ angehakt ist.
Future<bool?> _showRecoveryCode(BuildContext context, String code) {
  var noted = false;
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text(tr('Wiederherstellungs-Code')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Falls du das Passwort vergisst, kommst du nur mit diesem Code an deine Dropbox-Daten. Aufschreiben und sicher aufbewahren.')),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(code,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: 1)),
                  ),
                  IconButton(
                    tooltip: tr('Kopieren'),
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: noted,
                onChanged: (v) => setState(() => noted = v ?? false),
                title: Text(tr('Ich habe den Code notiert')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: noted ? () => Navigator.pop(c, true) : null, child: Text(tr('Verschlüsseln'))),
        ],
      ),
    ),
  );
}
