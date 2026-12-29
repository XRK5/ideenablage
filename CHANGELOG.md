# Neuigkeiten

Jede Version bekommt hier einen Abschnitt `## v<Version>`. Beim Release wird genau dieser
Abschnitt als Text auf die GitHub-Release-Seite übernommen (Knopf „Neuigkeiten“ in der App).

## v1.26.0

**Landkarten: neuer Editor** (Welt und Region)
- Neue Karte: Kartenart (Welt, Region, leer oder eigenes Bild) und Stil wählen. Vier Stile, jederzeit umschaltbar: Pergament, Farbig, Tusche, Blaupause.
- Land malen: Die Küste mit Uferlinien zeichnet die App selbst, glatt bis zackig.
- Gelände malen: Wald, Gras, Wüste, Schnee, Sumpf, Fels, auf Wunsch gleich mit passenden Stempeln.
- Linien: Fluss, Straße, Handelsweg, Grenze. Alle Punkte lassen sich später verschieben.
- Streupinsel: viele Bäume, Berge, Häuser … auf einmal, Wege bleiben frei.
- Reiche als farbige Flächen, mit einer Idee verknüpft.
- Freie, gebogene Schrift für Meere, Gebirge, Reiche und Orte.
- Stempel: mehrere markieren, kopieren, spiegeln, frei drehen, färben, vor und zurück; eigene Bilder als Stempel. Beim Vergrößern bleiben sie scharf.
- Ebenen ausblenden, sperren und umsortieren. Maßstab und Legende.
- Als PNG oder PDF speichern.
- Rückgängig und Wiederholen für alles. Handy: Werkzeuge schweben unten, ein Finger zeichnet, zwei verschieben und zoomen.
- Vorhandene Karten, Pins und Stempel bleiben, wie sie sind.

Neues Datenformat für Karten: bitte alle Geräte zusammen aktualisieren.

**Nichts geht mehr verloren**
- Storyboard: Das Seitenfeld überschreibt keinen Text mehr, der gerade unter „Dateien & mehr“ geändert wurde.
- Landkarten: Änderungen bleiben erhalten, wenn die App geschlossen wird oder ein Abgleich neue Daten bringt.
- Ideen ohne Titel und Text bleiben, wenn sie z. B. Typ, Steckbrief, Tags oder eine Erinnerung haben.
- Abgleich: Wurde eine Idee auf zwei Geräten geändert, bleibt die ältere Fassung als Kopie erhalten.

**Dateien und Bilder (Linux und Windows)**
- Aus dem Dateimanager in eine Idee, auf eine Karte der Pinnwand oder aufs Storyboard ziehen. Auf freier Fläche entsteht eine neue Idee.
- Mit Strg+V einfügen, auch Bilder und Bildschirmfotos.

**Kalender**
- KDE: Einstellungen → Kalender → „Eigene Termine im KDE-Kalender“ zeigt die Termine in KOrganizer und Merkuro (nur lesen, ohne Erinnerungen).
- Größere Felder mit Uhrzeit, blättern per Wischen oder Pfeiltasten, Doppelklick auf einen Tag legt einen Termin an.
- Abonnierte Kalender: Ort, Ende und Notiz sichtbar, Erinnerung je Kalender einstellbar.
- Fixes: mehrtägige Google-Termine mit Uhrzeit, falscher Titel „Alarm notification“, Sommerzeit bei mehrtägigen Terminen und im .ics-Export, Reihenfolge am Tag, Serien auf einen anderen Wochentag schieben, entfernte Abos verschwinden sofort.
- Erinnerungen sagen „heute“, „morgen“ oder das Datum.

**Bewegen in der App**
- Ein Zurück für alles: Pfeil, Esc, Alt+Links oder Maustaste. Alt+Rechts geht wieder vor, auch zwischen verknüpften Ideen.
- Schnellsuche mit Strg+K. Strg+1 bis 5 wechselt den Bereich, Strg+N legt eine Idee an, Strg+F sucht.
- Jede Ansicht merkt sich ihren Stand, auch die Welt-Zeitleiste. Sie lässt sich jetzt bedienen wie die anderen Flächen und zeichnet schneller.
- Die Suche findet auch Text aus dem Steckbrief. Lexikon in der Leiste am Handy.

**Pinnwand, Storyboard, Einstellungen**
- Pinnwand: kompaktere Karten ohne Bild, Menü per Rechtsklick, mehrere Ideen auf einmal bearbeiten.
- Storyboard: schmalere Leiste am PC, X am Seitenfeld, mehrere Ideen auf einmal aufs Board legen.
- Einstellungen sind in Gruppen geordnet.

**Außerdem**
- PC: Beim Klick ins Fenster holt die App Neues von anderen Geräten, wenn der letzte Abgleich etwas her ist.
- Klarere Meldungen bei Problemen mit Dropbox und Updates.

## v1.25.0

**Sparsamer im Hintergrund** (gleiche Funktionen, weniger Netz, Akku und Schreibzugriffe)
- Dropbox: Die App fragt nur noch nach Änderungen statt jedes Mal die ganze Dateiliste zu holen. Der Knopf „Abgleichen“ holt zur Sicherheit weiter die ganze Liste, sonst einmal am Tag.
- Mehrere Dateien werden gleichzeitig hoch- und heruntergeladen: Große Importe und der erste Abgleich auf einem neuen Gerät gehen deutlich schneller.
- Handy-Hintergrundprüfung: liest die Daten nur noch ein, wenn sich in Dropbox etwas geändert hat (sonst höchstens alle 6 Stunden, damit Erinnerungen vorausgeplant bleiben).
- Nach einem Abgleich werden nur geänderte Dateien neu gelesen.
- Abgleich-Merkdatei und abonnierte Kalender werden nur noch geschrieben, wenn sich etwas geändert hat; Kalender-Server dürfen „nicht geändert“ melden.
- Reste von Updates werden gelöscht (Handy: alte APK, Windows: Setup-Dateien im Temp-Ordner).
- Sehr große Landkarten-Bilder werden verkleinert im Arbeitsspeicher gehalten (Datei und Pins bleiben unverändert).

**Kleine Wünsche**
- Landkarten: Die zuletzt geöffnete Karte wird beim nächsten Öffnen wieder gezeigt (pro Welt).
- Importierte .ics-Dateien stehen in den Einstellungen unter „Abonnierte Kalender“ mit (x): Damit lassen sich alle Termine einer Datei auf einmal löschen. Früher importierte Dateien stehen dort als „Früher importiert“; einmal neu importieren, dann erscheint ihr Name.

## v1.24.0

**Karten-Editor**
- Speichern-Schalter wie im Storyboard: Änderungen an Pins und Stempeln werden beim Verlassen der Karte gespeichert oder (Schalter aus) verworfen. Strg+S speichert sofort.
- Rückgängig (Knopf oder Strg+Z).
- Kacheln: Schalter „An Kacheln ausrichten“ (10 bis 60 Kacheln breit). Neue Stempel rasten ein, pro Stempel per Rechtsklick an/aus.
- Stempel in 90°-Schritten drehen (Knopf, Rechtsklick oder Taste R), Rechtsklick-Menü mit Löschen (auch Entf).
- Stempel-Auswahl rechts nach Gruppen (Gebäude, Natur, Wege & Zeichen) mit Suchfeld.

**Storyboard am Handy aufgeräumt**
- Oben nur noch eine Zeile: Board, Speichern, Board/Zeitleiste und ⋮ (Abschnitt, Abzweig, Rückkehr, Alles zeigen, Welt-Ansichten, Vollbild).
- Werkzeuge schweben unten (Idee, Notiz, Verbinden, Auswählen, Farbe, Rückgängig/Wiederholen), einklappbar.
- Markiertes bekommt eine Leiste oben: Bearbeiten, Umranden, Angleichen, Duplizieren, Vom Board nehmen.
- Bearbeiten öffnet ein Blatt von unten, am Griff in der Höhe ziehbar; die Karte rutscht darüber ins Bild.
- Vollbild blendet Kopfzeile und App-Leiste aus (Zurück-Taste beendet es).

**Fixes**
- Linux: Das Fenster wurde bei bestimmten Fensterhöhen schwarz (z. B. beim Anlegen einer Karte). Die App zeichnet am PC jetzt standardmäßig mit Impeller. Neue Einstellung „Grafik“: Wer ohne Grafikkarte arbeitet, kann auf Skia zurückschalten (gilt nach Neustart).

## v1.23.0

**Landkarten und Symbole**
- 247 Symbole von game-icons.net: als Symbol für Pins (Rechtsklick bzw. Pin antippen → „Symbol wählen …“) und für Ideen im Steckbrief. Ohne Bild zeigt die Idee ihr Symbol, z. B. auf der Pinnwand und der Karte.
- Stempel-Modus auf Landkarten: 81 gezeichnete Kartenteile (Burgen, Berge, Wälder, Schiffe, Wege …) setzen, verschieben, größer/kleiner machen, löschen.
- Neue Karte: eigenes Bild, leeres Pergament (3 Varianten) oder Beispielkarte.
- Credits im Karten-Menü und in CREDITS.md.

## v1.22.0

**Storyboard**
- Beziehungsnetz, Welt-Zeitleiste und Landkarten sind aus der Seitenleiste ins Storyboard gezogen (Knöpfe rechts in der Werkzeugleiste). Zurück-Pfeil, Esc oder die Zurück-Taste am Handy führen zurück.

**Fixes**
- Kategorien einer Welt, die es auf dem Gerät nicht gibt, bleiben in der ersten Welt sichtbar.
- Zeitalter können rückwärts zählen (z. B. „v. F.“): 300 v. F. steht jetzt vor 100 v. F.
- Neue Ideen und umgewandelte Notizkarten im Storyboard sowie importierte Boards bleiben in der gewählten Welt.
- Welt löschen: gleichnamige Kategorien werden umbenannt statt still zusammengelegt.
- Kategorie in andere Welt umziehen: Zeitalter ziehen mit, Weltdaten bleiben lesbar.
- Release-Seiten zeigen jetzt die Neuigkeiten.

## v1.21.0

**Worldbuilding Update 2**
- Weltdatum = Zeitalter + Jahr. Zeitalter legst du pro Welt fest (z. B. „245 n. F.“). Ereignisse mit Datum und „bis“, Figuren mit Geburt und Tod.
- Neue Welt-Zeitleiste: Zeitalter als Bänder, Ereignisse als Punkte oder Spannen, Figuren als Lebensbalken. Zoom, Tippen öffnet die Idee.
- Neue Landkarten: Bild hochladen, verschieben und zoomen, Pins zu Ideen oder zu Detailkarten (mit „Zurück“). Ideen zeigen, auf welcher Karte sie liegen.

**Fixes und Wünsche**
- Eingebauter Typ „Kultur“.
- Storyboard-Vorschau und Bearbeiten-Panel zeigen Typ, Steckbrief, Beziehungen und erkannte Namen.
- Beziehungsnetz: „Idee hinzufügen“ wie im Storyboard, Figur direkt anlegen, Speichern-Schalter, zwei Schilder pro Beziehung.
- Storyboard: Karten richten sich im Abschnitt nicht mehr von selbst aus (nur über „Angleichen“).

Neues Datenformat: bitte alle Geräte zusammen aktualisieren.

## v1.20.0

**Worldbuilding Update 1**
- Welten in der Seitenleiste, jede mit eigenen Kategorien, Pinnwand und Storyboards. Bisherige Kategorien bilden die Welt „Meine Ideen“.
- Ideen-Typen mit Steckbrief-Feldern (8 Standard-Typen plus eigene), Typ-Filter auf der Pinnwand.
- Idee: Steckbrief, Beziehungen, Teil von/Teile, Gliederung, erkannte Namen im Text.
- Lexikon und Beziehungsnetz.

**Android**
- Updates werden in der App geladen und installiert, die alte Version schließt sich.
- Pinnwand wird beim Scrollen nicht mehr schwarz.

Neues Datenformat: bitte alle Geräte zusammen aktualisieren.
