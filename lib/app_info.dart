/// Versionsnummer der App. Muss zu `version:` in pubspec.yaml passen (ein Test prüft das).
const appVersion = '1.11.0';

/// Höchste Formatnummer des Datenordners, die diese App versteht (Datei `format.json`).
/// Wird erhöht, wenn sich der Aufbau der Daten so ändert, dass ältere Versionen sie nicht mehr
/// richtig lesen können (z. B. Verschlüsselung). Ältere Apps gleichen dann nicht mehr ab.
/// 2 (ab 1.11.0): Serientermine, Sprungkarten (Abzweig/Rückkehr) und Kartengrößen im Storyboard.
const dataFormat = 2;
