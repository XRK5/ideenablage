/// Versionsnummer der App. Muss zu `version:` in pubspec.yaml passen (ein Test prüft das).
const appVersion = '1.10.0';

/// Höchste Formatnummer des Datenordners, die diese App versteht (Datei `format.json`).
/// Wird erhöht, wenn sich der Aufbau der Daten so ändert, dass ältere Versionen sie nicht mehr
/// richtig lesen können (z. B. Verschlüsselung). Ältere Apps gleichen dann nicht mehr ab.
const dataFormat = 1;
