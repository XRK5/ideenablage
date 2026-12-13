import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'i18n.dart';
import 'models.dart';
import 'store.dart';

/// Versorgt das Android-Widget „Heute“: legt die Termine der nächsten zwei Wochen ab, sobald sich
/// etwas ändert. Das Widget sucht sich daraus selbst den heutigen Tag (stimmt so auch nach Mitternacht).
class TodayWidgetFeed {
  TodayWidgetFeed(this.store);
  final AppStore store;
  static const _channel = MethodChannel('ideenablage/widget');
  Timer? _debounce;
  String? _last;

  void start() {
    if (!Platform.isAndroid) return;
    store.addListener(_soon);
    _push();
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _push);
  }

  Future<void> _push() async {
    final json = jsonEncode(todayWidgetData(store, DateTime.now()));
    if (json == _last) return;
    try {
      await _channel.invokeMethod('updateToday', json);
      _last = json;
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}

/// Daten für das Widget: je Tag die Termine (ohne angelegte Ideen), ganztägige zuerst.
Map<String, dynamic> todayWidgetData(AppStore store, DateTime now, {int days = 14}) {
  final out = <Map<String, dynamic>>[];
  String two(int n) => n.toString().padLeft(2, '0');
  for (var i = 0; i < days; i++) {
    final d = DateTime(now.year, now.month, now.day + i);
    final items = store.itemsOn(d).where((it) => it.kind != DayItemKind.idea).toList()
      ..sort((a, b) {
        if (a.time == null && b.time == null) return 0;
        if (a.time == null) return -1;
        if (b.time == null) return 1;
        return a.time!.compareTo(b.time!);
      });
    if (items.isEmpty) continue;
    out.add({
      'day': dayKey(d),
      'items': [
        for (final it in items)
          {
            'title': it.label.isEmpty ? tr('Ohne Titel') : it.label,
            'time': it.time == null
                ? ''
                : (it.event?.end != null && it.dayCount == 1
                    ? '${two(it.time!.hour)}:${two(it.time!.minute)} – '
                        '${two(it.time!.add(it.event!.duration).hour)}:${two(it.time!.add(it.event!.duration).minute)}'
                    : '${two(it.time!.hour)}:${two(it.time!.minute)}'),
            'where': it.event?.location.trim() ?? '',
            'kind': switch (it.kind) {
              DayItemKind.holiday => tr('Feiertag'),
              DayItemKind.external => it.external!.feed.name,
              DayItemKind.reminder => tr('Erinnerung'),
              _ => it.dayNo > 0 ? tr('Tag {0}/{1}', {'0': it.dayNo, '1': it.dayCount}) : '',
            },
            'color': _color(it),
            'done': it.done,
          },
      ],
    });
  }
  return {'generated': now.toIso8601String(), 'days': out};
}

int _color(DayItem it) => switch (it.kind) {
      DayItemKind.event => 0xFF15803D,
      DayItemKind.external => it.external!.feed.color,
      DayItemKind.holiday => 0xFFB45309,
      DayItemKind.reminder => 0xFFBE185D,
      DayItemKind.idea => 0xFF4F46E5,
    };
