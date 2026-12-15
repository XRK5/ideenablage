/// Versionsnummer der App. Muss zu `version:` in pubspec.yaml passen (ein Test prüft das).
const appVersion = '1.14.0';

/// Höchste Formatnummer des Datenordners, die diese App versteht (Datei `format.json`).
/// Wird erhöht, wenn sich der Aufbau der Daten so ändert, dass ältere Versionen sie nicht mehr
/// richtig lesen können (z. B. Verschlüsselung). Ältere Apps gleichen dann nicht mehr ab.
/// 2 (ab 1.11.0): Serientermine, Sprungkarten (Abzweig/Rückkehr) und Kartengrößen im Storyboard.
/// 3 (ab 1.12.0): Dropbox-Kopie verschlüsselt (nur wenn eingeschaltet, siehe sync/crypto.dart).
const dataFormat = 3;

/// Formatnummer ohne Verschlüsselung: damit gleichen Geräte mit 1.11 weiter ab.
const plainDataFormat = 2;

/// Formatnummer, sobald die Dropbox-Kopie verschlüsselt ist.
const encryptedDataFormat = 3;
