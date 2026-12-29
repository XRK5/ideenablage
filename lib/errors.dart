import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;

import 'i18n.dart';

/// Kurze, übersetzte Meldung statt der technischen Beschreibung (z. B. „Failed host lookup“).
String friendlyError(Object e) => switch (e) {
  SocketException() || ClientException() || HandshakeException() => tr('Keine Internetverbindung.'),
  TimeoutException() => tr('Keine Antwort. Bitte später nochmal versuchen.'),
  _ => '$e',
};
