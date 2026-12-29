import 'dart:io';

import 'package:flutter/services.dart';

/// Echte Schriften statt der Kästchen-Schrift der Tests: Breiten und Umbrüche wie in der App.
Future<void> loadRealFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(File('$dir/$f').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await loader.load();
  }

  await family('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await family('MaterialIcons', ['MaterialIcons-Regular.otf']);
}
