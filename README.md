# Ideenablage

Private App zum Sammeln von Ideen mit Bildern und Dokumenten, dazu ein Kalender mit Feiertagen,
abonnierten Kalendern (z. B. Google) und Erinnerungen. Läuft unter Linux (Arch) und Android.

## Installieren

Jeder Push baut die App automatisch (GitHub → **Actions** → letzter Lauf → **Artifacts**).

- **Android:** `Ideenablage-Android` herunterladen, entpacken, `Ideenablage.apk` aufs Handy kopieren und öffnen.
  Beim ersten Mal „Installation aus unbekannten Quellen“ erlauben.
- **Linux:** `Ideenablage-Linux` herunterladen, entpacken, dann
  ```sh
  tar xzf Ideenablage-linux-x64.tar.gz
  ./ideenablage/install.sh
  ```
  Unter Arch werden dafür `gtk3` und `libnotify` gebraucht (sind meist schon installiert).

## Funktionen

- Pinnwand mit Kategorien, Suche und Karten mit Bildvorschau
- Einträge mit Text und Dateiablage (Bilder, PDFs, beliebige Dateien)
- Kalender: Anlagedatum der Ideen, eigene Termine, Feiertage je Bundesland (offline berechnet),
  Kalender-Abos per iCal-Link (z. B. Google Kalender, nur lesen)
- Erinnerungen als Benachrichtigung (Android auch bei geschlossener App, Linux während die App läuft)
- Hell, dunkel oder wie das System

## Daten

Alles liegt als einzelne Dateien im Ordner `Dokumente/Ideenablage`:

```
categories/<id>.json
entries/<id>/entry.json
entries/<id>/files/…
events/<id>.json
```

Der Dropbox-Abgleich (Sync-Button) gleicht jede Datei einzeln ab: Die neuere Version gewinnt, Löschungen werden übertragen.

## Entwicklung

```sh
flutter pub get
flutter test
flutter run -d linux
```

## Dropbox einrichten (einmalig)

1. Auf <https://www.dropbox.com/developers/apps> **Create app** wählen: „Scoped access“, „App folder“, Name z. B. `Ideenablage-Rick`.
2. Im Reiter **Permissions** `files.content.write` und `files.content.read` anhaken, unten **Submit**.
3. Im Reiter **Settings** den **App key** kopieren.
4. In der App unter Einstellungen → Dropbox-Abgleich den App key einfügen, **Mit Dropbox verbinden**, im Browser erlauben und den angezeigten Code eintragen.
5. Auf jedem weiteren Gerät denselben App key verwenden und genauso verbinden.
