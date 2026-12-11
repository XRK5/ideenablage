# Ideenablage

Private App zum Sammeln von Ideen mit Bildern und Dokumenten, dazu ein Kalender mit Feiertagen,
abonnierten Kalendern (z. B. Google) und Erinnerungen. Läuft unter Linux (Arch) und Android.

## Installieren

Die fertigen Dateien gibt es unter **Releases** (rechts auf der Repository-Startseite).

### Android
1. `Ideenablage.apk` aus dem neuesten Release auf dem Handy herunterladen und öffnen.
2. Beim ersten Mal „Installation aus unbekannten Quellen“ für den Browser bzw. Dateimanager erlauben.
3. **Update:** neue APK genauso öffnen, sie installiert sich über die alte. Die Daten bleiben erhalten.

### Linux (Arch)
Variante A, einfach (ohne root):
```sh
tar xzf Ideenablage-linux-x64.tar.gz
./ideenablage/install.sh      # zum Aktualisieren mit der neuen Version einfach erneut ausführen
./ideenablage/uninstall.sh    # entfernt die App, deine Daten bleiben
```

Variante B, empfohlen: eigene pacman-Paketquelle. Einmal in `/etc/pacman.conf` ans Ende schreiben:
```ini
[ideenablage]
SigLevel = Optional TrustAll
Server = https://github.com/XRK5/ideenablage-arch/releases/download/repo
```
Dann `sudo pacman -Sy ideenablage`. Updates kommen danach ganz normal mit `sudo pacman -Syu`.
Wer vorher Variante A benutzt hat, führt vorher einmal `uninstall.sh` aus.
GitHub baut das Paket bei jedem Release selbst (Job `arch`, braucht das Secret `ARCH_REPO_TOKEN`).

Variante C, von Hand: `packaging/arch/PKGBUILD` und `Ideenablage-linux-x64.tar.gz` in einen Ordner legen,
dann `makepkg -si`.

Benötigt `gtk3` und `libnotify` (meist schon installiert).

### Neue Version veröffentlichen
Version in `pubspec.yaml` erhöhen (z. B. `1.2.0+3`, die Zahl hinter dem `+` muss immer steigen)
und auf `main` pushen. GitHub baut alles und legt das Release `v1.2.0` an.

## Funktionen

- Pinnwand mit Kategorien, Suche und Karten mit Bildvorschau
- Einträge mit Text und Dateiablage (Bilder, PDFs, beliebige Dateien)
- Kalender: Anlagedatum der Ideen, eigene Termine, Feiertage je Bundesland (offline berechnet),
  Kalender-Abos per iCal-Link (z. B. Google Kalender, nur lesen)
- Termine (eigene und aus Kalender-Abos) mit Ideen verknüpfen
- Automatischer Dropbox-Abgleich beim Start, etwa 5 Sekunden nach dem Schließen einer Idee oder eines Termins,
  beim Verlassen der App und beim Speichern bzw. Verlassen des Storyboards (kein Zeittakt)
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

Der Dropbox-Abgleich (Sync-Button oder automatisch) gleicht jede Datei einzeln ab: Die neuere Version gewinnt, Löschungen werden übertragen.

Seit Version 1.2.0 enthält `entry.json` zusätzlich `tags` (Liste von Schlagwörtern), `links` (IDs verknüpfter Ideen)
und `pinned` (angeheftet). Felder, die eine Version nicht kennt, bleiben beim Speichern erhalten.
Seit Version 1.5.0 enthält `events/<id>.json` das Feld `entryIds` (verknüpfte Ideen) und `entry.json` das Feld
`calendarLinks` (verknüpfte Abo-Termine mit Schlüssel aus der iCal-UID, bei Serien UID + Tag, sowie Titel und Datum).
Versionen vor 1.2.0 verwerfen diese Felder, wenn sie eine Idee speichern: alle Geräte deshalb gemeinsam aktualisieren.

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
