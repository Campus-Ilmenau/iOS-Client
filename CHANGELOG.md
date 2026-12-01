# Changelog

Alle nennenswerten Änderungen an der Campus-Ilmenau-App. Das Format folgt [Keep a Changelog](https://keepachangelog.com/de/1.1.0/). Der Stand wurde aus der Git-Historie (2026-10-26 bis 2026-11-11) zusammengestellt.

## [1.0.0] – Build 8

### Neu
- Mitteilungen: Auf „Heute“ erscheint eine Liste der Mitteilungen aus dem Backend (`/v1/announcements`). Im Vordergrund lädt sie alle 60 s neu.
- Systemmeldung und Selbstsperre: Die App liest `/v1/system-notice` und zeigt eine Meldung oder sperrt sich selbst, wenn das Backend es verlangt.
- Push-Nachrichten: Die App meldet das APNs-Geräte-Token ans Backend. In „Mehr“ gibt es einen Schalter dafür, und ein Link in der Nachricht öffnet den passenden Bereich der App.
- Push im Vordergrund: Eigenes Banner statt der Systemanzeige.
- Debug-Bereich in „Mehr“ mit dem Geräte-Token für den Testversand.

### Behoben
- Push: Tippen auf eine Nachricht konnte die App abstürzen („Call must be made on main thread“). Die Behandlung läuft jetzt auf dem Hauptthread.

### Technik
- Regressionstest mit einer echten Dev-Antwort für die Mitteilungen. Ein Fehlschlag beim Laden steht im Log.

### Zu prüfen
- Push braucht eine gültige APNs-Umgebung (Entitlement `aps-environment`) und im Backend das richtige Ziel (Sandbox bzw. Produktion). Ob TestFlight-Geräte Nachrichten erhalten, ist noch auf dem Gerät zu prüfen.

## [1.0.0] – Build 7

### Neu
- Englisch: Die App gibt es jetzt auf Deutsch und Englisch. Sie folgt der Sprache des Geräts (ist sie weder Deutsch noch Englisch, gilt Deutsch). Unter „Mehr“ → „Sprache“ lässt sie sich umstellen, ohne Neustart. Datum, Uhrzeit, Zahlen und Preise bleiben in der Schreibweise Deutschlands.
- Englisch auch in den Widgets, auf der Apple Watch, auf dem iPad und in Siri (Sätze, Karten, Kurzbefehle). Die englischen Siri-Texte sind noch nicht von einem Menschen geprüft.
- Mensa: Die Gerichte des heutigen Tages kommen auf Englisch, sobald das Backend sie freigibt. Übersetzte Titel tragen im Detail den Hinweis „Maschinell übersetzt“. Gerichte für morgen und später bleiben deutsch, bis ihr Tag da ist.
- Heute: Die Mensa-Kachel öffnet den Speiseplan und das Gericht, bei fehlendem Angebot steht ein Hinweis.
- Bibliothek: Die Merkliste hat Wischflächen in Zeilenhöhe (iPhone und iPad).
- Die Basis-URL der API hängt von der Build-Konfiguration ab: Debug spricht den Dev-Stand, Release die Produktion.

### Geändert
- Der Allergen-Filter arbeitet mit den Kürzeln der API (`Wz`, `Mi` …) statt mit den angezeigten Namen. Ein gespeicherter Filter wird beim ersten Start umgestellt. Vorher hätte er bei englischen Namen nichts mehr ausgeschlossen.
- Der Speicher der Widgets merkt sich die Sprache. Ein Stand in einer anderen Sprache wird nicht angezeigt, bis er neu geladen ist.

### Behoben
- Bibliothek: Auf dem iPad schob „Entfernen“ in der Merkliste die Karte bei offener Seitenleiste zu weit.
- Merkliste, Titelstatus und Fehlermeldungen des Katalogs standen teils fest auf Deutsch.

### Zu prüfen
- Release-Builds sprechen die Produktion. Dort liefert `lang=en` noch `translated: false`, die Gerichte erscheinen deshalb bis zur Freischaltung auf Deutsch.

## [1.0.0] – Build 6

### Behoben
- Bibliothek: Das Login-Sheet verlor beim Szenenwechsel die Eingabe. Dadurch blieben die Felder nach dem AutoFill per Touch ID leer. Auf dem Gerät noch zu prüfen.

## [1.0.0] – Build 5

### Behoben
- Bibliothek: Auf dem iPad blieb das Login-Sheet nach dem Ausfüllen per Passwort-AutoFill (Touch ID) leer. Das Formular ist neu aufgebaut. Auf dem Gerät noch zu prüfen.

## [1.0.0] – Build 4

Build 3 wurde von App Store Connect abgelehnt (Fehler 90626). Build 4 enthält dieselben Funktionen plus die Korrektur.

### Behoben
- Siri: Die Beschreibung der Kurzbefehle enthält das Wort „iPhone“ nicht mehr. Damit besteht der Upload.

## [1.0.0] – Build 3

### Apple Watch
- Neue Watch-App mit Mensa, „Heute Abend“ und Merkliste.
- Komplikationen, Widgets im Smart Stack und Siri auf der Apple Watch.
- Neu auf dem iPhone: „Gefunden“.

### iPad
- Navigation mit Tab-Leiste oben und Seitenleiste. Die Logo-Ziege läuft im Kopf der Seitenleiste ein.
- Heute in zwei Spalten, je nach Breite der Ansicht.
- Mensa mit allen Mensen als Spalten. Bei großer Schrift sind es höchstens zwei Spalten, und die Tageskacheln wachsen mit.
- Bibliothek mit drei bzw. zwei Spalten.
- Katalog mit Treffern und Titel nebeneinander.
- Merkliste mit Liste und Titel nebeneinander. Die Pfeiltasten ↑/↓ wechseln die Auswahl.
- Veranstaltungen mit Liste und Detail nebeneinander.
- „Mehr“ und Einstellungen mit Bereichen und Untermenü nebeneinander.

### Mehr
- Das App-Icon ist wählbar: Automatisch, Hell oder Dunkel, auf iPad und iPhone.

### Behoben
- Teilen als Bild über Nachrichten sendet keinen zusätzlichen Text mehr.
- Mensa: Karten in der Gerichteliste hatten ungleiche Höhen und abgeschnittene Texte.
- Bibliothek: Der Barcode-Scan der Thoska-Nummer im Login funktioniert.
- Events: Absturz beim Entfernen des Sterns im Filter „Gemerkt“.
- iPad: Einzelner Button im Titel steht mittig statt in der halben Spalte.
- iPad: Der Mensa-Kopf mit Filtern und Tagesleiste bleibt beim Scrollen stehen.
- Mehr: Der Kurzbefehle-Button hat Abstand oben und unten in der Zelle.
- Navigation: Der Rückfall nach 0,6 s für wartende Wünsche ist entfernt.
- Katalog: Ein langer Titel im schmalen Fenster bricht nicht mehr mitten im Wort.

### Technik
- Zustellung der Event-Links ist prüfbar und getestet.

## [1.0.0] – Build 2

Erste Version der App. Sie umfasst alle Funktionen, die in der Git-Historie bis zum Stand 2026-11-11 enthalten sind.

### Heute
- Startseite mit Tagesphasen. Je nach Uhrzeit zeigt sie Mensa, Abendessen oder Veranstaltungen.
- Karte „Heute Abend“ mit Veranstaltungen des Abends.
- Der Mensa-Filter gilt auch für die Essenskarten auf der Startseite.

### Mensa
- Speiseplan der Mensen mit Live-Daten, Auswahl künftiger Tage per Datumsauswahl und Wischen zwischen den Mensen.
- Filter nach Essensattributen, die auf dem Gerät gespeichert werden.
- Detailansicht zu jedem Gericht mit Nährwerten und Komponenten.
- Preise für Studierende, Mitarbeitende und Gäste.
- Öffnungszeiten.
- Das Label „vegetarisch“ erscheint auch bei veganen Gerichten.
- Zufällige, verspielte Ladetexte.

### Thoska
- Guthaben der Thoska per NFC auslesen.
- Animierte Karte, die sich per Wischgeste umdreht und das Guthaben zeigt.
- Verlauf des Guthabens, lokal mit SwiftData gespeichert.
- Gescannte Karten lassen sich benennen.

### Bibliothek
- Bibliothekskonto über GBV PAIA mit Ausleihen und Mitteilungen.
- Login-Sheet mit Scan der Benutzernummer per Kamera. Buchstaben in Benutzernummern werden akzeptiert.
- Katalogsuche mit Titelansicht und Merkliste. Die Ansicht aktualisiert sich per Pull-to-Refresh, und die Filter klappen bei der Suche ein.
- Bibliotheksausweis mit Strichcode, geschützt per Face ID.

### Events
- Veranstaltungsliste mit Filter, Detailansicht und Merkliste.
- Beim Hinzufügen zum Kalender lässt sich der Kalender auswählen.

### Teilen
- Teilkarten und Teilen-Menü für Gerichte, Veranstaltungen und Medien.

### Siri und Kurzbefehle
- Siri beantwortet Fragen zu Mensa heute, Öffnungszeiten, Abendessen und „Heute Abend“.
- Siri beantwortet Katalogsuche und Merkliste. Die Karten öffnen sich beim Suchbegriff, beim Titel oder in der Merkliste.
- Die App meldet Aktionen an Siri, damit die Widgets im Smart Stack passend eingeordnet werden.
- Im Bereich „Mehr“ gibt es Siri-Tipps.

### Widgets
- Widget „Mensa heute“ mit gemeinsamem Mensa-Filter über eine App Group.
- Widget „Heute Abend“.
- Sperrbildschirm-Widgets und Steuerelemente.
- Deeplinks aus den Widgets in die App.

### Mehr
- Ansicht „Gespeicherte Daten“.
- Einstellungen für Darstellung (Hell, Dunkel), alternative App-Icons und Links.

### Design
- Neue Oberfläche nach dem Design „Logo 2026“, als Submodul `Design/` eingebunden.
- Farben nur über Assets, Light und Dark. Dark Mode in Nachtblau.
- Schrift Plus Jakarta Sans für große Titel und Zahlen, sonst SF Pro mit Dynamic Type.
- Wiederkehrende Bausteine: TabBar, Card, Chip, Buttons, DiagonalBands, Toast und Ziegen-Ladeanimation.
- Start-Animation „Durch die Ziege“, die vom Launch Screen in die App übergeht.
- App-Icons als Light-, Dark- und Tinted-Variante.

### Technik
- Unit-Test-Target mit Tests für Mensa-Filter und Gerichtsdetails.
- String Catalog für Lokalisierung. Neue Nutzungsbeschreibungen für Kamera, Kalender und Fotos.
- Schemes für Widget-Extension und Test-Target.

### Dokumentation
- Screenshots für App Store und Website, Teilen-Bilder und Widget-Bilder.
- Analyse der Katalog-Such-API, englischer Siri-Entwurf und Testprotokoll für Siri auf dem Gerät.
