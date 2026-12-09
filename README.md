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

So lässt sich später jeder Eintrag einzeln mit Dropbox abgleichen.

## Entwicklung

```sh
flutter pub get
flutter test
flutter run -d linux
```
