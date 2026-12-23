# Ideenablage

A workspace for ideas, stories and fictional worlds: collect notes with pictures and files, plan on storyboards,
build worlds with profiles, relationships, timelines and maps, and keep your calendar in the same place.

For **Linux** (Arch and others), **Windows** and **Android**. Syncs through your own Dropbox, optionally encrypted. No account, no server.

> The app will be renamed to **KASP** with version 2.0.
> 🇩🇪 Deutsch: [siehe unten](#deutsch)

## Features

**Ideas**
- Idea board with categories, tags, search, filters, sorting and pinning
- Text and attached files (images, PDFs, anything); ideas can link to each other
- Mark ideas as done, with an overview and statistics

**Storyboards**
- Place ideas and notes freely, connect them with lines, group them in sections
- Templates (three acts, hero's journey) and a timeline view
- Share a board as a file, or turn it into a text prompt for an AI assistant

**Worldbuilding**
- Several worlds, each with its own categories, idea board and storyboards
- Profiles for characters, places, peoples, organizations, creatures, items, events, rules and cultures, plus your own types
- Lexicon of everything in a world; known names in your texts are recognized
- Relationship map between characters
- World timeline with your own eras and years
- Maps from your own image or on blank parchment, with pins, detail maps, symbols and map stamps

**Calendar**
- Your own events with repeats and reminders, holidays (Germany by state, USA and more countries)
- Subscribe to iCal calendars (e.g. Google Calendar, read-only) and import .ics files
- Link events and ideas, mark both as done
- Mini calendar window on the desktop (Linux and Windows)

**Everywhere**
- Dropbox sync (automatic or by button), optional password encryption of the Dropbox copy
- Backup, restore and export (Markdown, .ics)
- Android widgets ("New idea", "Today") and "Share with"
- English and German, light and dark mode

You only use what you need: without worlds it stays a simple place for ideas with a calendar.

## Install

Downloads are on the [Releases](https://github.com/XRK5/ideenablage/releases/latest) page.

**Android:** download `Ideenablage.apk` on your phone and open it (allow "install unknown apps" once).
The app tells you about new versions; updates install the same way, your data stays.

**Windows 10/11:** download `Ideenablage-Windows-Setup.exe` and run it (no admin rights needed).
The installer is not signed yet, so Windows shows "Windows protected your PC" the first time:
click "More info" → "Run anyway". The app checks for updates on start and installs them with one click. Your data is in `C:\Users\<you>\Ideenablage`
(not in OneDrive, so OneDrive and Dropbox don't sync the same files).

**Arch Linux (recommended):** add this to the end of `/etc/pacman.conf`:

```ini
[ideenablage]
SigLevel = Optional TrustAll
Server = https://github.com/XRK5/ideenablage-arch/releases/download/repo
```

then run `sudo pacman -Sy ideenablage`. Updates come with `sudo pacman -Syu`.

**Any Linux (AppImage):** download `Ideenablage-x86_64.AppImage`, make it executable and start it:

```sh
chmod +x Ideenablage-x86_64.AppImage
./Ideenablage-x86_64.AppImage
```

It adds itself to the app menu, checks for updates on start and updates itself with one click.
Keep it in a folder you can write to (e.g. `~/Applications`). Needs `gtk3`, `libnotify` and FUSE (`fuse2` or `fuse3`).

**Other Linux (without root):**

```sh
tar xzf Ideenablage-linux-x64.tar.gz
./ideenablage/install.sh      # run again to update
./ideenablage/uninstall.sh    # removes the app, keeps your data
```

Needs `gtk3` and `libnotify`.

## Dropbox setup

Every user connects their own Dropbox app (one time):

1. On <https://www.dropbox.com/developers/apps> choose **Create app**: "Scoped access", "App folder", any name.
2. Tab **Permissions**: tick `files.content.write` and `files.content.read`, then **Submit**.
3. Tab **Settings**: copy the **App key**.
4. In the app: Settings → Dropbox → paste the key, **Connect**, allow in the browser and enter the code.
5. Use the same key on every other device.

## Your data

Everything is stored as plain files in `Documents/Ideenablage`
(`entries/<id>/entry.json` + `files/`, `categories/`, `events/`, `boards/`, `worlds/`, `types/`, `maps/` and a few more).
Sync compares file by file: the newer one wins, deletions are carried over.
With encryption on, only the Dropbox copy is encrypted; local files stay readable.
Update all your devices together when a new version changes the data format.

## Feedback and help

- Bugs and ideas: [open an issue](https://github.com/XRK5/ideenablage/issues/new/choose)
- Security problems: see [SECURITY.md](SECURITY.md)
- Want to help: see [CONTRIBUTING.md](CONTRIBUTING.md)

## Development

Built with [Flutter](https://flutter.dev).

```sh
flutter pub get
flutter test
flutter run -d linux
```

**Release:** raise `version` in `pubspec.yaml` (e.g. `1.14.0+18`, the number after `+` must always grow)
and push to `main`. GitHub Actions builds the APK, the Linux package, the AppImage and the Windows installer, creates the release `v1.14.0`
and updates the Arch repository (needs the secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ARCH_REPO_TOKEN`).
Without a new version nothing is published, and changes to documentation only do not start a build.

## License

[GPL-3.0](LICENSE)

Bundled symbols and map stamps: see [CREDITS.md](CREDITS.md) (game-icons.net, CC BY 3.0; Kenney, CC0).

## Deutsch

Ideenablage ist ein Arbeitsplatz für Ideen, Geschichten und eigene Welten. Für Linux (Arch und andere), Windows und Android,
Abgleich über die eigene Dropbox, auf Wunsch verschlüsselt. Ohne Konto, ohne Server.

- **Ideen:** Pinnwand mit Kategorien, Tags, Suche und Filtern; Text, Bilder und Dateien; Ideen untereinander verknüpfen.
- **Storyboards:** Karten frei anordnen, mit Linien verbinden, in Abschnitte gruppieren; Vorlagen und Zeitleiste.
- **Worldbuilding:** mehrere Welten, Steckbriefe (Figuren, Orte, Völker …), Lexikon, Beziehungsnetz,
  Welt-Zeitleiste mit eigenen Zeitaltern, Landkarten mit Pins und Stempeln.
- **Kalender:** Termine, Erinnerungen, Feiertage, abonnierte Kalender, .ics-Import, Mini-Kalender auf dem Desktop.

- **Installieren:** neueste Datei unter [Releases](https://github.com/XRK5/ideenablage/releases/latest),
  Arch-Paketquelle und Befehle wie oben unter [Install](#install).
- **Dropbox:** Schritte wie oben unter [Dropbox setup](#dropbox-setup), die App zeigt sie auch in den Einstellungen.
- **Fehler melden:** [Issue anlegen](https://github.com/XRK5/ideenablage/issues/new/choose), gern auf Deutsch.
