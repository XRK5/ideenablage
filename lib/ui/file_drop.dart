import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../i18n.dart';
import '../main.dart';
import '../models.dart';
import 'theme.dart';

/// Was aus einem anderen Programm hereinkommt: Dateien von der Platte oder ein Bild ohne Datei
/// (Bildschirmfoto, Bild aus dem Browser). Nur am PC: aufs Fenster gezogen oder mit Strg+V.
/// Gegenstücke: linux/runner/file_drop.cc und windows/runner/file_drop.cpp.
class Incoming {
  Incoming.files(Iterable<String> all) : name = '', data = null {
    for (final f in all) {
      FileSystemEntity.isDirectorySync(f) ? folders.add(f) : paths.add(f);
    }
  }

  Incoming.image(this.name, Uint8List this.data);

  final List<String> paths = [];

  /// Ordner kommen nicht mit, sie werden nur gemeldet.
  final List<String> folders = [];

  final String name;
  final Uint8List? data;

  int get count => data != null ? 1 : paths.length;

  /// Ist etwas zum Ablegen dabei? Sonst sagt es kurz, warum nicht.
  bool usable(BuildContext context) {
    if (count > 0) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(folders.isEmpty ? tr('Hier lassen sich nur Dateien und Bilder ablegen.') : tr('Ordner werden nicht übernommen.')),
        duration: const Duration(seconds: 3),
      ),
    );
    return false;
  }

  static Future<Incoming> _read(String name, Uint8List data) async {
    // Windows legt kopierte Bilder als BMP ab, das ist unnötig groß.
    if (name.toLowerCase().endsWith('.bmp')) {
      if (await _asPng(data) case final png?) return _read('.png', png);
    }
    // Nur eine Endung: der Name kommt von hier.
    if (name.startsWith('.')) name = '${tr('Bild')} ${DateFormat('yyyy-MM-dd HH.mm.ss').format(DateTime.now())}$name';
    return Incoming.image(name, data);
  }

  static Future<Uint8List?> _asPng(Uint8List data) async {
    try {
      final codec = await ui.instantiateImageCodec(data);
      final image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      codec.dispose();
      return png?.buffer.asUint8List();
    } catch (e) {
      debugPrint('Bild nicht lesbar: $e');
      return null;
    }
  }

  /// Dateien oder ein Bild aus der Zwischenablage, sonst null.
  static Future<Incoming?> clipboard() async {
    if (!Desktop.takesFiles) return null;
    final files = await Desktop.clipboardFiles();
    if (files.isNotEmpty) return Incoming.files(files);
    // Kopierter Text bleibt Text, auch wenn das Programm ihn zusätzlich als Bild anbietet. Eine Web-Adresse
    // legen Browser dagegen neben ein kopiertes Bild.
    String text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    } on PlatformException {
      text = '';
    }
    if (text.isNotEmpty && !RegExp(r'^https?://\S+$').hasMatch(text)) return null;
    final image = await Desktop.clipboardImage();
    return image == null ? null : _read(image.name, image.data);
  }
}

/// Legt [x] in die Dateiablage von [e] und sagt kurz Bescheid.
Future<void> addIncoming(BuildContext context, Entry e, Incoming x) async {
  final store = AppScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final data = x.data;
  final failed = data == null ? await store.addFilePaths(e, x.paths) : await store.addFileData(e, x.name, data);
  final ok = x.count - failed.length;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        [
          if (ok > 0) countLabel(ok, tr('1 Datei hinzugefügt.'), tr('{n} Dateien hinzugefügt.')),
          if (failed.isNotEmpty) tr('Nicht lesbar: {0}', {'0': failed.join(', ')}),
          if (x.folders.isNotEmpty) tr('Ordner werden nicht übernommen.'),
        ].join(' '),
      ),
      duration: Duration(seconds: failed.isEmpty && x.folders.isEmpty ? 2 : 4),
    ),
  );
}

/// Bereich, auf dem sich Dateien aus anderen Programmen ablegen lassen. Liegen mehrere übereinander,
/// gilt der oberste (die Karte vor der Pinnwand).
class FileTarget extends StatefulWidget {
  const FileTarget({
    super.key,
    required this.onFiles,
    this.hint,
    this.radius = 0,
    this.paste = false,
    this.pasteInFields = false,
    required this.child,
  });

  /// [at] ist die Stelle im Fenster, null beim Einfügen mit Strg+V.
  final Future<void> Function(Incoming x, Offset? at) onFiles;

  /// Was beim Loslassen an dieser Stelle passiert (steht beim Ziehen unten im Bereich).
  final String Function(Offset at)? hint;
  final double radius;

  /// Auch Strg+V, solange niemand tippt; mit [pasteInFields] auch in den Textfeldern darin.
  final bool paste, pasteInFields;
  final Widget child;

  @override
  State<FileTarget> createState() => _FileTargetState();
}

class _FileTargetState extends State<FileTarget> {
  static bool _listening = false;

  /// Bereich, über dem gerade etwas schwebt.
  static _FileTargetState? _hovered;

  bool _over = false;
  String? _hint;
  late final _fieldPaste = _PasteFiles(_paste);

  @override
  void initState() {
    super.initState();
    if (!Desktop.takesFiles) return;
    if (!_listening) {
      _listening = true;
      Desktop.channel.setMethodCallHandler(_onWindow);
    }
    if (widget.paste) FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    if (_hovered == this) {
      _hovered = null;
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    }
    FocusManager.instance.removeLateKeyEventHandler(_onKey);
    super.dispose();
  }

  // ---- Ziehen: Meldungen der Fensterhülle ----

  static Future<Object?> _onWindow(MethodCall call) async {
    switch (call.method) {
      case 'dragOver':
        final [x as double, y as double] = call.arguments as List;
        final at = Offset(x, y);
        final to = _targetAt(at);
        _hover(to, to?.widget.hint?.call(at));
        return to != null;
      case 'dragLeave':
        _hover(null);
      case 'drop':
        _hover(null);
        final m = call.arguments as Map;
        final at = Offset(m['x'] as double, m['y'] as double);
        final to = _targetAt(at);
        if (to == null) return null;
        final name = m['name'], data = m['data'];
        final x = name is String && data is Uint8List
            ? await Incoming._read(name, data)
            : Incoming.files([...?(m['files'] as List?)?.whereType<String>()]);
        if (to.mounted && x.usable(to.context)) await to.widget.onFiles(x, at);
      default:
        throw MissingPluginException();
    }
    return null;
  }

  static void _hover(_FileTargetState? to, [String? hint]) {
    if (to != _hovered) {
      _hovered?._show(false, null);
      final router = GestureBinding.instance.pointerRouter;
      if (_hovered == null) router.addGlobalRoute(_onPointer);
      if (to == null) router.removeGlobalRoute(_onPointer);
      _hovered = to;
    }
    to?._show(true, hint);
  }

  /// Solange aus einem anderen Programm gezogen wird, bekommt die App keine Mausbewegung. Kommt eine,
  /// ist es vorbei, auch wenn das Ende einmal nicht gemeldet wurde.
  static void _onPointer(PointerEvent _) => _hover(null);

  /// Oberster Bereich an dieser Stelle. Was ein Fenster (Dialog, Menü) verdeckt, zählt nicht.
  static _FileTargetState? _targetAt(Offset at) {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (view == null) return null;
    final hits = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hits, at, view.viewId);
    for (final hit in hits.path) {
      if (hit.target case RenderMetaData(metaData: final _FileTargetState to) when to.mounted) return to;
    }
    return null;
  }

  void _show(bool over, String? hint) {
    if (!mounted || (over == _over && hint == _hint)) return;
    setState(() {
      _over = over;
      _hint = hint;
    });
  }

  // ---- Strg+V ----

  /// true = es waren Dateien oder ein Bild. Sonst bleibt es beim gewöhnlichen Einfügen.
  Future<bool> _paste() async {
    final x = await Incoming.clipboard();
    if (x == null || !mounted) return false;
    if (x.usable(context)) await widget.onFiles(x, null);
    return true;
  }

  /// Kommt nur, wenn kein Textfeld die Tasten gebraucht hat.
  KeyEventResult _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.keyV || !mounted) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    if (!kb.isControlPressed || kb.isAltPressed || kb.isShiftPressed) return KeyEventResult.ignored;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return KeyEventResult.ignored;
    unawaited(_paste());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (!Desktop.takesFiles) return widget.child;
    final pal = Palette.of(context);
    Widget child = widget.child;
    if (widget.pasteInFields) child = Actions(actions: {PasteTextIntent: _fieldPaste}, child: child);
    if (widget.hint != null) {
      child = Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          if (_hint case final hint?)
            Positioned(
              left: 24,
              right: 24,
              bottom: 24,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: pal.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: pal.accent),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_download_outlined, size: 18, color: pal.accentText),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            hint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.accentText),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return MetaData(
      metaData: this,
      behavior: HitTestBehavior.translucent,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: _over ? Border.all(color: pal.accent, width: 3) : null,
        ),
        child: child,
      ),
    );
  }
}

/// Strg+V in einem Textfeld: erst nach Dateien und Bildern sehen, sonst fügt das Feld wie gewohnt ein.
class _PasteFiles extends Action<PasteTextIntent> {
  _PasteFiles(this.take);
  final Future<bool> Function() take;

  @override
  Object? invoke(PasteTextIntent intent) {
    final field = callingAction;
    unawaited(
      take().then((taken) {
        if (!taken) field?.invoke(intent);
      }),
    );
    return null;
  }
}
