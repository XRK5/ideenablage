import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'store.dart';
import 'ui/board.dart';
import 'ui/calendar.dart';
import 'i18n.dart';

/// Empfängt auf Android Schnell-Notizen (Startbildschirm-Widget) und Inhalte aus „Teilen mit“.
class Intake {
  Intake(this.store, this.navigatorKey);
  final AppStore store;
  final GlobalKey<NavigatorState> navigatorKey;
  static const _channel = MethodChannel('ideenablage/intent');

  /// Nach dem ersten Bild aufrufen, damit der Navigator bereitsteht.
  Future<void> start() async {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onIntent') await _handle(call.arguments);
    });
    try {
      await _handle(await _channel.invokeMethod('takePending'));
    } on PlatformException catch (e) {
      debugPrint('Intake: $e');
    }
  }

  Future<void> _handle(Object? raw) async {
    if (raw is! Map) return;
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    // Zurück zur Pinnwand, damit die neue Idee nicht über einer anderen geöffnet wird
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    final catId = store.quickNoteCategoryId;
    switch (raw['type']) {
      case 'day':
        // Widget „Heute“ angetippt: Kalender an diesem Tag öffnen.
        calendarRequest.value = parseDayKey(raw['day'] as String?) ?? DateTime.now();
      case 'quick':
        final e = await store.createEntry(catId);
        if (!ctx.mounted) return;
        await openEntry(ctx, e, isNew: true);
      case 'share':
        final shared = sharedToEntry(
          text: raw['text'] as String?,
          subject: raw['subject'] as String?,
        );
        final files = (raw['files'] as List?)?.whereType<String>().toList() ?? [];
        final e = await store.createEntry(catId);
        e.title = shared.title;
        e.text = shared.text;
        if (files.isNotEmpty) {
          await store.addFilePaths(e, files);
          for (final f in files) {
            unawaited(File(f).parent.delete(recursive: true).then((_) {}, onError: (_) {}));
          }
        }
        await store.saveEntry(e);
        if (!ctx.mounted) return;
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
          SnackBar(content: Text(tr('Als neue Idee gespeichert.')), duration: Duration(seconds: 2)),
        );
        await openEntry(ctx, e);
    }
  }
}

/// Macht aus geteiltem Text Titel und Text einer Idee.
({String title, String text}) sharedToEntry({String? text, String? subject}) {
  final body = (text ?? '').trim();
  final subj = (subject ?? '').trim();
  if (subj.isNotEmpty) return (title: subj, text: body);
  if (body.isEmpty) return (title: '', text: '');
  final firstLine = body.split('\n').first.trim();
  // Reiner Link: Link als Text, Titel bleibt leer zum Selbst-Ausfüllen
  if (RegExp(r'^https?://\S+$').hasMatch(body)) return (title: '', text: body);
  if (firstLine.length <= 60 && body.contains('\n')) {
    return (title: firstLine, text: body.substring(body.indexOf('\n') + 1).trim());
  }
  return (title: '', text: body);
}
