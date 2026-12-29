import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import 'theme.dart';

/// Tippt gerade jemand in ein Textfeld? Dann gehören die Tasten dem Textfeld.
bool typingInField() {
  final c = FocusManager.instance.primaryFocus?.context;
  return c != null && (c.widget is EditableText || c.findAncestorStateOfType<EditableTextState>() != null);
}

/// Gemeinsame Bedienung von Beziehungsnetz, Landkarten und Welt-Zeitleiste, genauso wie im Storyboard:
/// Ziehen schiebt, Mausrad zoomt an der Maus (mit Umschalt schieben), zwei Finger auf Touchscreen
/// und Touchpad zoomen und schieben, + − F auf der Tastatur.
mixin PanZoom<T extends StatefulWidget> on State<T> {
  Offset pan = Offset.zero;
  double zoom = 1;
  double get minZoom => .25;
  double get maxZoom => 2.5;

  /// Größe der sichtbaren Fläche.
  Size view = Size.zero;

  final Map<int, Offset> pointers = {};

  /// Wo der Finger bzw. die Maus aufgesetzt hat; null, sobald daraus eine Zwei-Finger-Geste wurde.
  Offset? downAt;

  /// Weiter als ein paar Pixel bewegt: Ziehen statt Antippen.
  bool moved = false;

  double? _pinchDist;
  double _zoomStart = 1;
  Offset _anchor = Offset.zero;

  /// Bildschirmstelle → Stelle auf der Fläche; [fromWorld] ist der Weg zurück (noch ohne [pan]).
  Offset toWorld(Offset local) => (local - pan) / zoom;
  Offset fromWorld(Offset world) => world * zoom;

  double _clamp(double z) => z.clamp(minZoom, maxZoom).toDouble();

  void zoomAt(Offset local, double factor) => setState(() {
    final a = toWorld(local);
    zoom = _clamp(zoom * factor);
    pan = local - fromWorld(a);
  });

  void zoomBy(double factor) => zoomAt(view.center(Offset.zero), factor);

  /// Zeigt [r] (Koordinaten der Fläche) ganz und mittig.
  void fitRect(Rect r, {double? max}) {
    if (view.isEmpty || r.isEmpty) return;
    zoom = math.min(view.width / r.width, view.height / r.height).clamp(minZoom, max ?? maxZoom).toDouble();
    pan = view.center(Offset.zero) - r.center * zoom;
  }

  /// Aufgesetzt. true = zweiter Finger: Zoomen beginnt, Gezogenes loslassen.
  bool pointerDown(PointerDownEvent ev) {
    if (pointers.isEmpty) moved = false;
    // Daumentasten der Maus heißen Zurück und Vorwärts, nicht Ziehen oder Klicken.
    if (ev.buttons & (kBackMouseButton | kForwardMouseButton) != 0) return true;
    pointers[ev.pointer] = ev.localPosition;
    if (pointers.length == 1) {
      downAt = ev.localPosition;
      return false;
    }
    downAt = null;
    if (pointers.length == 2) {
      final ps = pointers.values.toList();
      _pinchDist = math.max(1, (ps[0] - ps[1]).distance);
      _zoomStart = zoom;
      _anchor = toWorld((ps[0] + ps[1]) / 2);
    }
    return true;
  }

  /// Bewegt. Gibt den Weg seit dem letzten Mal zurück, wenn gezogen wird, sonst null
  /// (noch kein Ziehen, oder zwei Finger zoomen gerade).
  Offset? pointerMove(PointerMoveEvent ev, {VoidCallback? onStart}) {
    final last = pointers[ev.pointer];
    if (last == null) return null;
    pointers[ev.pointer] = ev.localPosition;
    if (_pinchDist != null && pointers.length >= 2) {
      final ps = pointers.values.toList();
      setState(() {
        zoom = _clamp(_zoomStart * (ps[0] - ps[1]).distance / _pinchDist!);
        pan = (ps[0] + ps[1]) / 2 - fromWorld(_anchor);
      });
      return null;
    }
    // Nach einer Zwei-Finger-Geste zählt der übrig gebliebene Finger nicht mehr.
    if (downAt == null) return null;
    if (!moved) {
      if ((ev.localPosition - downAt!).distance <= 6) return null;
      moved = true;
      onStart?.call();
    }
    return ev.localPosition - last;
  }

  /// Losgelassen. true = es war ein Antippen bzw. Klick.
  bool pointerUp(PointerEvent ev) {
    final tap = ev is PointerUpEvent && pointers.length == 1 && downAt != null && !moved;
    pointers.remove(ev.pointer);
    if (pointers.length < 2) _pinchDist = null;
    if (pointers.isEmpty) downAt = null;
    return tap;
  }

  void pointerSignal(PointerSignalEvent ev) {
    if (ev is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isShiftPressed) {
      setState(() => pan -= Offset(ev.scrollDelta.dy, ev.scrollDelta.dx));
    } else {
      zoomAt(ev.localPosition, math.pow(0.999, ev.scrollDelta.dy).toDouble());
    }
  }

  // Touchpad (zwei Finger)
  void padStart(PointerPanZoomStartEvent ev) {
    _zoomStart = zoom;
    _anchor = toWorld(ev.localPosition);
  }

  void padUpdate(PointerPanZoomUpdateEvent ev) => setState(() {
    zoom = _clamp(_zoomStart * ev.scale);
    pan = ev.localPosition + ev.pan - fromWorld(_anchor);
  });

  /// + − F wie im Storyboard.
  KeyEventResult panZoomKey(KeyEvent ev, VoidCallback fitAll) {
    if (ev is KeyUpEvent || typingInField()) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isAltPressed || k.isMetaPressed) return KeyEventResult.ignored;
    final key = ev.logicalKey;
    if (key == LogicalKeyboardKey.add || key == LogicalKeyboardKey.numpadAdd) {
      zoomBy(1.2);
    } else if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
      zoomBy(1 / 1.2);
    } else if (key == LogicalKeyboardKey.keyF) {
      setState(fitAll);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }
}

/// − 80 % + und „Alles zeigen“, auf allen Flächen gleich.
class ZoomButtons extends StatelessWidget {
  const ZoomButtons({super.key, required this.onZoom, required this.onFit, this.label});
  final ValueChanged<double> onZoom;
  final VoidCallback onFit;

  /// Zoomstufe zwischen den Knöpfen.
  final Widget? label;

  static Widget percent(BuildContext context, double zoom) => Text(
    '${(zoom * 100).round()} %',
    textAlign: TextAlign.center,
    style: TextStyle(fontSize: 13, color: Palette.of(context).muted),
  );

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(tooltip: tr('Verkleinern (−)'), onPressed: () => onZoom(1 / 1.2), icon: const Icon(Icons.remove)),
      if (label != null) SizedBox(width: 48, child: label),
      IconButton(tooltip: tr('Vergrößern (+)'), onPressed: () => onZoom(1.2), icon: const Icon(Icons.add)),
      IconButton(tooltip: tr('Alles zeigen (F)'), onPressed: onFit, icon: const Icon(Icons.fit_screen_outlined)),
    ],
  );
}
