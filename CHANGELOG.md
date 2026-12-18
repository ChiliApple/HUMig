# Changelog

## v2.1.44 - 2026-12-18
### 📱 Fernbedienung
- **Testmeldung für Push-Meldungen:** Unter Mehr gibt es den Knopf "Testmeldung senden". Damit lässt sich prüfen, warum eine Push-Meldung nicht ankommt, ohne auf einen langen Vorgang am PC zu warten.
  - Das Handy zeigt zuerst eine Meldung direkt, ohne Push-Dienst. Danach schickt der PC sofort einen Push nur an dieses Handy.
  - Nach höchstens 30 Sekunden steht am Handy, ob der Push-Dienst angenommen hat, ob der Push am Handy angekommen ist und ob die Meldung angezeigt wurde.
- **Rückmeldung nach jedem Push:** Das Handy meldet dem PC nach jeder Push-Meldung, ob sie angekommen ist und ob sie angezeigt werden konnte, bei Fehlern mit Grund. Das steht in der Konsole und im Zugriffsprotokoll der Fernbedienung.
- **Abo wird abgeglichen:** Beim Öffnen von Mehr vergleicht das Handy sein Abo für Push-Meldungen mit dem am PC gespeicherten. Hat der Browser das Abo erneuert, übernimmt HUMig das neue. Bisher ging der Push dann an das alte Abo.

### 🚧 Grenzen
- Die Rückmeldung kommt nur an, wenn das Handy im selben Netz wie der PC ist.
- Das Handy übernimmt die neue Fassung der App beim nächsten Öffnen. Erst danach gibt es Knopf und Rückmeldung.
- "Meldung angezeigt" heißt, dass der Browser die Meldung angenommen hat. Ob Android sie wirklich zeigt, sieht HUMig nicht. Beim Samsung Browser kamen Meldungen der installierten App nicht an, im normalen Browser-Tab schon. Die Fernbedienung dann im Tab öffnen.

### ✅ Qualität
- Tests: 1546 bestanden

## v2.1.43 - 2026-12-16
### 💾 Backup und Restore
- **Kein falscher Alarm "Massenlöschung" mehr nach Browser-Updates:** Chrome, Edge, Brave und Vivaldi ersetzen bei einem Update von Erweiterungen und eigenen Bausteinen ganze Versionsordner (z. B. "6.11.14_1" durch "6.11.19_0"). Im fortlaufenden Backup sah das aus wie ein Verschlüsselungstrojaner, weil auf einmal viele Dateien an der Quelle fehlten.
  - Solche alten Versionsordner zählen jetzt nicht mehr zur Massenlöschung. Sie werden wie andere gelöschte Dateien nach _GELOESCHT gelegt und beim Restore nicht zurückgespielt.
  - Das gilt nur, wenn der fehlende Ordner wie eine Version heißt (nur Zahlen mit Punkten) und HUMig an der Quelle im selben Ordner eine andere Version sicher lesen konnte.
  - Die Konsole nennt, wie viele Dateien aus alten Versionsordnern stammen.
  - Ein fortgeführtes Backup mit diesem falschen Alarm verliert ihn beim nächsten Lauf.

### 🚧 Grenzen
- Die Ausnahme gilt nur für die Profile von Chrome, Edge, Brave und Vivaldi. Benutzerdateien, Daten auf dem Systemlaufwerk und Zusätzliche Ordner werden wie bisher geprüft, damit z. B. ein gelöschter Ordner "2024" neben "2025" weiter auffällt.
- Ältere Backups mit dem falschen Alarm, die nicht mehr fortgeführt werden, behalten den Hinweis. Die automatische Aufbewahrung bleibt dann bis zu 14 Tage nach diesem Backup ausgesetzt.

### ✅ Qualität
- Tests: 1532 bestanden

## v2.1.42 - 2026-12-15
### 🎨 Oberfläche
- **Bereiche lassen sich überall verschieben:** Wo zwei Listen oder Bereiche nebeneinander oder untereinander liegen, gibt es jetzt einen Trenner zum Ziehen. Die Position wird gemerkt und beim nächsten Start wiederhergestellt.
  - App-Updates: zwischen verfügbaren Updates und Verlauf sowie zwischen Update-Liste und Quellen/Ausnahmen.
  - Server-Backup: zwischen VM-Liste und Platten/Verlauf.
  - Backup und Restore: Breite der rechten Spalte.
  - Softwareverteilung, Treiberverteilung, Programm-Katalog bearbeiten und Geräte (AD): zwischen Liste und Details bzw. Aktionen.
- **Anfasser zum Vergrößern:** Alle Fenster, deren Größe sich ändern lässt, haben rechts unten den Anfasser.

### 🔄 App-Updates
- **Klarer Hinweis beim ersten Einrichten des WinGet-Moduls:** Fehlt die feste Version des Moduls noch, sagt die Konsole jetzt, dass sie beim Suchen oder Aktualisieren eingerichtet wird und bis dahin die vorhandene Version gilt. Bisher stand dort "fehlt", obwohl HUMig sie gleich danach installierte.

### ✅ Qualität
- Tests: 1516 bestanden

## v2.1.41 - 2026-12-15
### 🔄 App-Updates
- **WinGet-Modul 1.30.320:** HUMig richtet für die App-Updates jetzt die feste Version 1.30.320 des WinGet-Moduls von Microsoft ein (vorher 1.29.380). Die Prüfung der Signatur aller Moduldateien bleibt gleich.
  - Die bisherige Version 1.29.380 bleibt installiert. HUMig richtet 1.30.320 beim nächsten Suchen oder Aktualisieren ein. Klappt das nicht (z. B. ohne Internet), arbeitet HUMig mit der bisherigen Version weiter und versucht es nach 24 Stunden wieder.

### 🚧 Grenzen
- Bestehende Zeitpläne der App-Updates verwenden 1.30.320 erst, wenn man den Zeitplan einmal neu speichert. Bis dahin laufen sie wie bisher mit 1.29.380.

### ✅ Qualität
- Tests: 1508 bestanden

## v2.1.40 - 2026-12-15
Stable-Release der Testversionen 2.1.39 bis 2.1.40 - "Fernwartung ohne Domäne".

### 🔌 Verbinden
- **Anmeldedaten merken:** Das Anmeldefenster hat einen Haken "In der Anmeldeinformationsverwaltung ... speichern". Mit Haken legt HUMig Benutzer und Kennwort für diesen PC in der Windows-Anmeldeinformationsverwaltung des Kontos ab, unter dem HUMig läuft.
  - Gespeichert wird erst, wenn das Verbinden geklappt hat.
  - Beim nächsten Verbinden mit diesem PC nimmt HUMig die gespeicherten Daten, auch nach einem Neustart. Die Konsole sagt, dass sie aus der Anmeldeinformationsverwaltung kommen.
  - Stimmt das Kennwort nicht mehr, kommt einmal das Anmeldefenster mit gesetztem Haken. Das neue Kennwort ersetzt dann das alte. Ohne Haken wird der Eintrag nach dem Verbinden entfernt.
  - Gespeicherte Daten eines PCs werden nie für einen anderen PC verwendet, auch nicht von Werkzeugen und App-Updates. Wechselt man zu einem PC mit eigenem gespeicherten Eintrag, nimmt HUMig diesen.
- **Explorer-Frage beim Verbinden:** Hat HUMig eigene Anmeldedaten für einen anderen PC und läuft es mit Administratorrechten, fragt es gleich nach dem Verbinden einmal, wie sich der Explorer anmelden soll. Bisher kam die Frage erst beim ersten Öffnen eines Ordners.
  - Läuft HUMig unter demselben Konto wie der Desktop, speichert "Speichern" die Anmeldedaten direkt für den Explorer, ohne zweite Kennworteingabe.
  - Läuft HUMig unter einem anderen Konto, öffnet sich wie bisher die Anmeldekonsole unter dem Desktop-Konto, nur ohne Explorer-Fenster am Ende.
  - Neu ist "Nicht nötig": HUMig fragt für diesen PC nicht mehr, der Explorer fragt dann selbst. Schließen mit Esc oder X merkt nichts, HUMig fragt beim nächsten Start wieder.
  - Gemerkt wird je PC, an dem HUMig läuft, und je Windows-Konto. Von der USB-Platte an einem anderen PC fragt HUMig dort also neu.

### 🛠️ Werkzeuge
- **Gespeicherte Anmeldedaten zeigt die Einträge von HUMig:** Sie stehen als "HUMig: PC" in der Liste und lassen sich dort löschen.
  - Läuft HUMig unter demselben Konto wie der Desktop und löscht man dort den Eintrag des Explorers für einen PC, fragt HUMig beim nächsten Verbinden wieder.
  - Läuft HUMig unter einem anderen Konto, liegt der Eintrag des Explorers beim Desktop-Konto und erscheint hier nicht. Löschen geht dann in der Systemsteuerung des Desktop-Kontos (Anmeldeinformationsverwaltung). HUMig fragt danach nicht von selbst wieder, der Explorer fragt selbst nach dem Kennwort.
- **PowerShell 7 für Ziel-PCs auf 7.6.11:** HUMig richtet auf Ziel-PCs jetzt PowerShell 7.6.11 ein (neuer Stand von Microsoft, feste Prüfsumme). Ein früher von HUMig eingerichtetes PowerShell 7.6.10 ersetzt HUMig beim nächsten Lauf der App-Updates.
  - Das Entpacken braucht das Windows-Modul für ZIP-Archive nicht mehr. Auf PCs, denen dessen Sprachdateien fehlen, scheiterte die Einrichtung von PowerShell 7 bisher schon beim Laden des Moduls.

### 💾 Backup und Restore
- **Feste Programm-Module nur mit Daten:** "iPhone/iPad-Backups", "KeePass-Konfiguration", "Autodesk" und die anderen festen Module der Gruppe PROGRAMME erscheinen im Reiter Backup nur noch, wenn ihre Ordner beim gewählten Benutzer vorhanden sind. Die Vorlage "Komplett" hakt sie sonst nicht mehr an.
  - Ausgeblendet wird nur, wenn sicher feststeht, dass keiner der Ordner existiert. Lässt sich das nicht prüfen (kein Zugriff, Zeitgrenze, Registry des Benutzers nicht geladen), bleibt das Modul wie bisher sichtbar. Kann HUMig die Ordner-Umleitung des Benutzers nicht lesen, meist weil er am PC nicht angemeldet ist, nennt die Konsole das als Grund.
  - Module mit Registry-Einträgen werden nie ausgeblendet.
  - Die Konsole nennt die ausgeblendeten Module. Eigene Vorlagen bleiben unverändert.
  - Zeitpläne und neu gespeicherte Vorlagen behalten die ausgeblendeten Module der gewählten Vorlage, auch bei "Komplett". Entstehen die Daten später, werden sie mitgesichert.

### 📱 Fernbedienung
- **Bericht am Handy bleibt offen:** Manche Handy-Browser laden den Bericht zweimal hintereinander. Der Bericht erschien deshalb kurz und dann kam "nicht mehr verfügbar". Die Adresse gilt jetzt nach dem ersten Laden noch 15 Sekunden für dieselbe Adresse im Netz.

### 🚧 Grenzen
- Läuft HUMig unter einem anderen Konto als der Desktop, gibt man das Kennwort für den Explorer einmal je PC zusätzlich in der Konsole ein. HUMig kann es aus Sicherheitsgründen nicht an das andere Konto weitergeben.
- Die gespeicherten Anmeldedaten gelten nur für das Konto, unter dem HUMig läuft, und nur an diesem PC.
- Gespeicherte Anmeldedaten kann jedes Programm lesen, das unter demselben Windows-Konto läuft wie HUMig. Am sichersten läuft HUMig deshalb unter einem eigenen Admin-Konto, nicht unter dem Konto, mit dem man täglich arbeitet.
- Administratoren dieses PCs können gespeicherte Anmeldedaten eines anderen Kontos ebenfalls auslesen.
- Aufträge für mehrere PCs nutzen gespeicherte Anmeldedaten nur, wenn sie für alle PCs der Liste gelten, sonst die eigene Anmeldung.

### ✅ Qualität
- Tests: 1508 bestanden

## v2.1.39 - 2026-12-14
### 💾 Backup und Restore
- **Knopf "Abmelden" neben der Benutzerauswahl:** Ist der gewählte Benutzer am PC angemeldet, erscheint oben neben "Benutzer" der Knopf "Abmelden". Er meldet nach einer Rückfrage genau diesen Benutzer ab, damit offene Dateien beim Backup mitgesichert werden.
  - Danach lädt HUMig die Benutzerliste neu, oben steht dann nicht mehr "[angemeldet]". Das gilt auch für Werkzeuge > Angemeldete Benutzer.
  - Läuft gerade ein Backup oder Restore, fragt HUMig vorher nach. Die eigene Sitzung von HUMig wird nie abgemeldet.
  - Im Benutzer-Modus ist der Knopf ausgeblendet.
- **Spiele und Apps aus dem Microsoft Store werden ausgelassen:** Die Ordner `XboxGames` und `WpSystem` kommen bei "Daten auf Systemlaufwerk" nicht mehr ins Backup, auch mit eigenen Ausnahmen.
  - Diese Ordner sind für normale Konten gesperrt, das Backup endete deshalb mit Fehler. Zurückspielen lässt sich ihr Inhalt ohnehin nicht, die Spiele werden über die Xbox-App neu installiert.

### 🛠️ Werkzeuge
- **Fernwartung für PCs ohne AD-Domäne:** "Fernwartung aktivieren" fragt am PC selbst ("Lokal") zusätzlich, ob lokale Admin-Konten für den Fernzugriff freigegeben werden sollen.
  - Ohne diese Freigabe sperrt Windows lokale Admin-Konten (zum Beispiel PC\Admin) für den Zugriff von einem anderen PC, HUMig meldete dann "Zugriff verweigert".
  - Die Frage kommt nur, wenn HUMig am PC selbst läuft und der PC in keiner AD-Domäne ist. Bei Nein läuft alles wie bisher.
  - Der vorherige Wert steht im Protokoll am PC. Zurücknehmen ist in HUMig nicht vorgesehen.

### 🔌 Verbinden
- **Verständliche Hinweise, wenn ein PC nicht erreichbar ist:** HUMig sagt jetzt, was zu tun ist.
  - "RPC-Server nicht verfügbar": Der PC ist aus bzw. nicht im Netz, oder die Firewall am PC lässt WMI nicht durch. HUMig nennt den Weg über "Lokal" und "Fernwartung aktivieren".
  - "Zugriff verweigert": nennt auch den Fall eines lokalen Kontos an einem PC ohne Domäne.
  - Ist der Name des PCs nicht auflösbar, meldet HUMig das als DNS-Problem. Bisher kam dafür ebenfalls "RPC-Server nicht verfügbar".
- **Bei "Zugriff verweigert" fragt HUMig nach Anmeldedaten:** Wie der Explorer bei C$ öffnet HUMig ein Fenster für Benutzer und Kennwort und verbindet danach gleich neu. Die Anmeldedaten gelten nur, bis HUMig beendet wird.
  - Das Fenster kommt auch bei falschem Benutzer oder Kennwort wieder. Ohne Kontonamen (nur "PC\") lässt es "Verbinden" nicht zu und zeigt einen Hinweis.
  - Vorgeschlagen wird der Benutzer, der zuletzt an diesem PC verwendet wurde (nur der Name, nie das Kennwort), sonst der Name des PCs.
  - Höchstens drei automatische Abfragen hintereinander für denselben PC, ein eigener Klick auf "Verbinden" setzt das zurück. "Abbrechen" beendet die Abfrage.
  - Rechtsklick auf "Verbinden" verwendet dasselbe Fenster. Bisher kam dort unter PowerShell 7 keine Abfrage.
- **Ordner, Prüfungen und Remote-PowerShell nutzen die eingegebenen Anmeldedaten:** Solange HUMig mit einem PC verbunden ist, hält es mit deinen Anmeldedaten eine Verbindung zu ihm offen. Ordnerauswahl und Prüfungen über `\\PC\C$` gehen damit ohne eigene Anmeldung.
  - Getrennt wird beim Wechsel des PCs oder der Anmeldedaten, bei "Lokal", nach gescheitertem Verbinden und beim Beenden.
  - "Remote-PowerShell" fragt nicht mehr nach dem Kennwort. HUMig übergibt die Anmeldedaten verschlüsselt (nur für dein Windows-Konto lesbar), das neue Fenster löscht die Datei sofort.
- **Explorer für einen anderen PC ohne Kennwortabfrage von Windows:** Der Explorer läuft immer unter dem Windows-Konto, das am Bildschirm angemeldet ist, und kennt die Anmeldedaten von HUMig nicht. Läuft HUMig mit Administratorrechten und mit eigenen Anmeldedaten, fragt es beim ersten Öffnen ("Laufwerke (C$)", Laufwerksmenü, Profilordner) einmal je PC, ob gespeichert werden soll. Der Dialog nennt das Windows-Konto, um das es geht.
  - Danach öffnet sich ein Konsolenfenster unter diesem Konto. Der Benutzer ist schon eingetragen, du gibst nur das Kennwort ein. Danach geht der Explorer auf.
  - "Speichern" legt die Anmeldedaten in der Windows-Anmeldeinformationsverwaltung dieses Kontos ab und prüft sie gleich mit einem Zugriff auf C$. Stimmt das Kennwort nicht, wird nichts gespeichert. Für einen gespeicherten PC fragt HUMig danach nicht mehr, auch nach einem Neustart.
  - "Nur bis Abmeldung" speichert nichts. Schlägt die Anmeldung fehl, öffnet sich der Explorer trotzdem und fragt selbst.
  - Das Kennwort geht dabei nie durch HUMig. Ohne Administratorrechte oder ohne eigene Anmeldedaten (zum Beispiel mit einem Domänen-Admin-Konto) öffnet sich der Explorer direkt wie bisher.
- **Das eigene Verbindungskonto gilt nicht als angemeldet:** Das Profil des Kontos, mit dem HUMig verbunden ist, wird nicht mehr vorgewählt und nicht als "[aktiv]" mit Knopf "Abmelden" gezeigt. Seine Registry hat nur die Verbindung von HUMig geladen. Erkannt wird es über die SID, auch bei IP-Adresse, UPN oder Microsoft-Konto.
- **Admin-Freigabe C$ wird mit den Anmeldedaten geprüft:** Sind Anmeldedaten für den PC gesetzt, prüft HUMig C$ damit.
  - Bisher stand dort "NICHT erreichbar", obwohl C$ mit den Anmeldedaten ging, und am PC entstand jedes Mal eine fehlgeschlagene Anmeldung.

### 🔄 App-Updates
- **Hinweis, wenn ein Programm für alle Benutzer im Benutzerkonto scheitert:** Findet winget ein Programm, das für alle Benutzer installiert ist, als SYSTEM nicht (0x8A150014), versucht HUMig es wie bisher im Benutzerkonto. Scheitert es dort, sagt die Meldung jetzt, woran es meist liegt.
  - Beispiel: GIMP 2 auf GIMP 3, im Benutzerkonto "Installer meldet Fehler (Code 1)".
  - Neu dazu: Der Installer brauchte im Benutzerkonto vermutlich Adminrechte. Abhilfe: am PC die Abfrage bestätigen oder als Administrator aktualisieren.
  - Gilt nach dem nächsten "Updates suchen".

### 📱 Fernbedienung
- **Ziel des Vorgangs am Handy:** Unter dem Titel des laufenden Vorgangs steht jetzt, um welchen PC und Benutzer es geht, zum Beispiel "PC \ Benutzer". Bei App-Updates stehen die PCs.
- **Push-Meldungen nachvollziehbar:** Die Konsole zeigt jetzt auch, wenn eine Meldung beim Push-Dienst abgegeben wurde, oder dass kein Handy Benachrichtigungen eingeschaltet hat. Bisher standen dort nur Fehler.

### 🚧 Grenzen
- Aus der Ferne lässt sich die Freigabe lokaler Admin-Konten nicht setzen, weil HUMig ohne sie gar nicht auf den PC kommt. Dafür HUMig am PC selbst starten.
- Bei "Fernwartung aktivieren" für mehrere PCs wird die Freigabe nie gesetzt.
- Auch Geräte, die nur in Entra ID (Intune) sind, gelten als nicht in einer Domäne. Dort ist die Freigabe meist nicht nötig.

### ✅ Qualität
- Tests: 1355 bestanden

## v2.1.38 - 2026-12-09
### 🔄 App-Updates
- **Programme, die nur für einen Benutzer registriert sind, werden in seinem Konto aktualisiert:** Manche MSI-Programme stehen in der Liste "für alle Benutzer", sind bei Windows aber nur für den Benutzer registriert, der sie installiert hat (zum Beispiel Blender, von einem Benutzer ohne Adminrechte installiert). HUMig erkennt das jetzt und zeigt in der Spalte "Bereich" den Benutzer statt "alle Benutzer".
  - Bisher lief das Update als SYSTEM und endete sofort mit "Deinstallation der alten Version fehlgeschlagen" (0x8A150030), weil SYSTEM das Programm nicht kennt.
  - Gilt nach dem nächsten "Updates suchen", solange der Benutzer angemeldet ist.
- **Hinweis bei 0x8A150030 ergänzt:** Die Meldung nennt jetzt auch den Fall "nur für einen Benutzer installiert".

### 🚧 Grenzen
- Verlangt der Installer im Benutzerkonto Adminrechte, muss am PC jemand die Abfrage bestätigen. Ohne Bestätigung bricht HUMig das Programm nach 15 Minuten ab und macht mit den übrigen weiter.
- Der Zeitplan (als SYSTEM, ohne Anmeldung) kann solche Programme weiterhin nicht aktualisieren.

### ✅ Qualität
- Tests: 1258 bestanden
## v2.1.37 - 2026-12-07
### 💾 Backup und Restore
- **"Daten auf Systemlaufwerk" im Backup sichtbar:** Der Ordner `DATA_C` im Backup ist nicht mehr versteckt. Bisher wirkte der Ordner `DataC` im Explorer leer, obwohl die Daten vollständig gesichert waren.
  - Ursache: Beim Kopieren eines ganzen Laufwerks übernimmt der Zielordner die Eigenschaften "Versteckt" und "System" des Laufwerks.
  - Gilt auch für "Zusätzliche Ordner", wenn dort ein ganzes Laufwerk eingetragen ist.
  - Beim Restore zurück auf das Laufwerk bleiben die Eigenschaften des Laufwerks selbst unverändert.
  - Ältere Backups werden beim nächsten Fortführen von selbst berichtigt. Backups, die nicht fortgeführt werden, bleiben, wie sie sind: Die Daten sind da, im Explorer mit "Ausgeblendete Elemente" und "Geschützte Systemdateien" sichtbar.
- **Größe fortgeführter Backups stimmt:** Ein fortgeführtes Backup zeigt jetzt die Größe dessen, was wirklich im Backup liegt.
  - Bisher wurden absichtlich ausgelassene Dateien mitgezählt, zum Beispiel die Auslagerungsdatei und die Datei für den Ruhezustand. Ein fortgeführtes Backup wirkte dadurch um viele GB größer als ein neues mit demselben Inhalt.
  - Betroffen waren die Spalte "Groesse", der Bericht und die Übersicht. Am Inhalt der Backups war nichts falsch.
  - Die Angabe wird beim nächsten Fortführen berichtigt.

### ✅ Qualität
- Tests: 1249 bestanden

## v2.1.36 - 2026-12-07
### 💾 Backup und Restore
- **Schließen heißt wirklich zu:** Wählst du in der Rückfrage "Programme geöffnet" vor Backup oder Restore "Schließen", bittet HUMig das Programm, sich zu schließen, und beendet nach 10 Sekunden, was dann noch läuft.
  - Programme, die nur im Infobereich laufen (zum Beispiel Citrix Workspace oder PowerToys), werden nach etwa 2 Sekunden beendet.
  - Programme, die nach dem Schließen ohne Fenster weiterlaufen (zum Beispiel ein Browser im Hintergrund), werden nach etwa 5 Sekunden beendet.
  - Zeigt ein Programm nach 10 Sekunden noch eine Rückfrage wie "Speichern?", wird es ebenfalls beendet. Ungespeichertes in diesem Programm ist dann verloren, das Protokoll nennt das Programm.
  - Bisher wurde in diesen Fällen das Modul übersprungen, die Einstellungen fehlten dann im Backup.
  - Die Auswahl "Schließen, notfalls beenden" gibt es in dieser Rückfrage nicht mehr.
  - Outlook wird weiter nie beendet, weil eine offene PST-Datei dabei beschädigt werden kann. Bleibt es offen, wird beim Backup das Modul übersprungen, beim Restore werden nur die PST-Dateien ausgelassen.
  - Windows Terminal und andere Konsolen werden ebenfalls nur gebeten und nie beendet.
  - Drückst du während der Wartezeit auf Abbrechen, wird nichts mehr beendet.
  - Geplante Backups ohne Rückfrage bleiben unverändert.
- **Browser startet sich neu:** Startet sich ein Browser beim Schließen sofort ohne Fenster neu (Hintergrundbetrieb, Startbeschleunigung von Edge), beendet HUMig ihn im Backup wieder, damit Cookies und Sitzung nicht gesperrt sind (nur am eigenen PC).
  - HUMig fasst bis zu 12 Sekunden nach, bis der Browser wegbleibt.
  - Bleibt er trotzdem ohne Fenster offen, steht das als Warnung im Protokoll und im Bericht, mit dem Grund, wenn das Beenden scheitert. Das Backup endet dann nicht mehr mit "OK". Das gilt auch für geplante Backups.
  - Öffnest du den Browser während des Backups selbst wieder, wird er nicht angefasst, gesperrte Dateien sind dann ein Hinweis.
- **Prüfung der laufenden Programme:** Die Prüfung vor Backup und Restore ist jetzt schnell, auch wenn Browser mit vielen Prozessen offen sind.
  - Bisher konnte sie nach 60 Sekunden abbrechen. Dann kam keine Rückfrage zum Schließen, und die Module liefen ohne Schließen weiter.

### 🎨 Oberfläche
- **Aktiver Reiter:** Der gewählte Reiter hat einen grünen Rand mit Schein, die anderen Reiter einen feinen Rand. Die Reiterleiste ist damit auf dem dunklen Hintergrund zu erkennen.

### 🧰 Werkzeuge
- **Alle offenen Programme schließen:** Läuft ein so geschlossenes Programm ohne Fenster weiter, beendet HUMig es nach etwa 10 Sekunden und nennt es in der Konsole.
  - Programme, die noch ein Fenster zeigen (Speichern-Abfrage), bleiben unangetastet.
  - Office-Programme und Kennwortverwaltungen werden nie beendet.
  - Programme, die nur im Infobereich laufen und kein Fenster hatten, bleiben offen.
  - Rückfrage und Hilfetext beschreiben das neue Verhalten.

### 🚧 Grenzen
- **Entfernter PC:** Das frühe Beenden von Programmen ohne Fenster gibt es nur am eigenen PC in der Sitzung des angemeldeten Benutzers. An einem entfernten PC wird erst nach den 10 Sekunden beendet.
- **App-Updates:** Die Rückfrage im Reiter App-Updates bleibt unverändert, dort gibt es weiter "Schließen" und "Schließen, notfalls beenden".

### ✅ Qualität
- Tests: 1231 bestanden

## v2.1.35 - 2026-12-04
### 💾 Backup und Restore
- **Programme ohne Fenster schließen:** Wählst du vor Backup oder Restore "Schließen", beendet HUMig PowerToys, das nur im Infobereich läuft, nach dem höflichen Versuch (ca. 2 Sekunden).
  - Das Protokoll sagt "beendet", Fehler beim Beenden stehen als Warnung.
  - Andere Programme ohne Fenster beendet HUMig nie hart: Das Modul wird übersprungen, und die Warnung nennt den Ausweg.
  - Beendet wird nur, wenn unter der Prozessnummer noch dasselbe Programm läuft.
- **Hinweis bei altem USMT:** Ist das USMT älter als das Windows des PCs (beim Restore auch des gesicherten PCs), steht ein Hinweis in Protokoll und Bericht.
  - Fassungen auf demselben Grundstand (z. B. 22H2 und 23H2) lösen keinen Hinweis aus.
  - Der Status des Backups oder Restores ändert sich dadurch nicht.
- **Berichte auf fremden PCs:** Darf der Browser des angemeldeten Benutzers den geschützten Backup-Ordner nicht lesen, öffnet HUMig Übersicht und Berichte als Kopie aus einem geschützten Ansichtsordner.
  - Die Kopie wird beim Beenden von HUMig gelöscht.
  - Berichte, auf die die Übersicht verweist (Spalte Protokoll), gehen in die Kopie mit.
  - Andere Verweise auf Dateien des Backups funktionieren in der Kopie nicht.
### 🎨 Oberfläche
- **Alle offenen Programme schließen:** Knopf, Rückfrage und Hilfetext sagen jetzt, was passiert: Die Programme werden gebeten, sich zu schließen, fragen bei ungespeicherten Daten selbst nach, Programme im Infobereich bleiben offen.
  - Nach etwa 3 Sekunden meldet die Konsole, wie viele Programme zu sind.
- **Knopffarben:** Die Rückfragen beim Signieren sind orange statt rot, "Neuer Code" im Handy-Fenster ist neutral statt blau.
### 🔄 App-Updates
- **Verlauf:** Das Statuswort "übersprungen" steht nicht mehr doppelt.
### 🗄️ Server-Backup
- **Ehrliche Angabe zur VM-Sicherung:** Rückfrage und Protokoll sagen "online, VMs laufen weiter" nur, wenn alle gewählten VMs online gesichert werden können.
  - Sonst steht, wie viele VMs online und wie viele nur offline gesichert werden (Einzahl und Mehrzahl).
- **Vorab-Prüfung:** Nach dem Klick auf "Server-Backup starten" erscheint sofort eine Meldung in der Konsole.
  - Bis zur Rückfrage zeigt der Mauszeiger Warten, der Startknopf bleibt solange gesperrt.
  - Die Konsole nennt die Dauer je Teilprüfung als Debug-Zeile.
- **Grund bei Fehlern:** Teams-Karte, Bericht und Verlauf nennen die Fehlerzeilen aus der Ausgabe der Windows Server-Sicherung.
- **Fehlläufe ohne falsche Zahlen:** Bei einem fehlgeschlagenen Lauf steht die Datenmenge als "geplant", das Schreibtempo entfällt.
- **Erinnerung an die aktuelle Platte:** Für die Platte, auf die der Lauf ging, lautet der Hinweis "erfolgreich sichern" statt "Platte wechseln".
  - Die Teams-Karte wird davon nicht orange. In der Statusübersicht bleibt der Hinweis eine Warnung.
- **Warnung bei VM-Dateien auf dem Systemlaufwerk:** Werden VMs und Host-System gesichert und liegen Konfiguration, Prüfpunkte oder Festplatten gewählter VMs auf dem Systemlaufwerk, warnt HUMig davor.
  - Die Warnung steht in der Rückfrage, im Protokoll und im Bericht, mit der Abhilfe: VM-Dateien auf ein anderes Laufwerk verschieben oder VMs und Host-System auf getrennte Platten sichern.
  - Scheitert die VM-Sicherung, nennen Teams-Karte, Bericht und Verlauf die Warnung als mögliche Ursache.
### 🚧 Grenzen
- **Server-Backup:** Nicht an einem Hyper-V-Host geprüft.
- **Programme ohne Fenster:** Nebenprozesse von PowerToys sind nicht am echten Gerät geprüft.
- **Berichtskopie:** Das Öffnen im Browser eines anderen Kontos ist nicht am echten Gerät geprüft. Freigaben über Gruppen zählen nicht als lesbar, dann entsteht eine unnötige Kopie.
- **Warnung zu VM-Dateien:** Sie erkennt nur das Systemlaufwerk, nicht als Ordner eingebundene Laufwerke.
### ✅ Qualität
- **Tests:** 1199 bestanden.

## v2.1.34 - 2026-12-04
### 📁 Backup-Ordner
- **HUMig samt Einstellungen kopiert:** Wird HUMig an einen anderen Ort kopiert (z. B. auf eine USB-Platte) und zeigt der Backup-Ordner noch auf den alten Ort, fragt HUMig beim Start einmal, wohin die Backups sollen.
  - Drei Knöpfe: "Im Programmordner speichern", "Alten Ordner behalten" und "Spaeter entscheiden".
  - Die Frage kommt auch dann, wenn es den alten Ordner an diesem PC nicht gibt, das Laufwerk aber schon (z. B. gespeichert ist `C:\Tools\HUMig\BACKUPS`, HUMig liegt jetzt auf `E:\HUMig`, einen Ordner `C:\Tools\HUMig` gibt es hier nicht). Voraussetzung: der gespeicherte Pfad existiert nicht, ein Teil davon heißt wie der Programmordner, und der Rest dahinter (z. B. BACKUPS) ist im Programmordner vorhanden. Der alte Ordner wird bis zur Antwort nicht angelegt.
  - Bis zur Antwort wird nichts gesichert, nichts gelöscht und nichts angelegt, auch kein Zeitplan. Bei "Spaeter entscheiden" kommt die Frage beim nächsten Start wieder.
  - "Alten Ordner behalten" merkt sich die Wahl. Gefragt wird erst wieder, wenn HUMig an einen anderen Ort kopiert wird.
  - Wählst du in den Einstellungen selbst einen Backup-Ordner, gilt das als Antwort, es kommt keine Frage.
  - Ein geplanter Lauf lenkt nie um, er schreibt nur eine Warnung ins Protokoll.
- **Programmordner als Maßstab:** Die Ordner für USMT, Software, Treiber und das Nach-Skript folgen dem Programmordner, sobald es sie dort gibt. Es kommt keine Frage, die Konsole nennt die Umstellung.
  - Wurde HUMig in einen anderen HUMig-Ordner kopiert, speichert HUMig die Umstellung dauerhaft.
  - Fehlt nur das alte Laufwerk (z. B. eine USB-Platte mit anderem Buchstaben) oder der alte Ordner, gilt die Umstellung zunächst nur bis zum Beenden, die Einstellungen bleiben unverändert. Dauerhaft gespeichert wird sie nur, wenn der Backup-Ordner denselben alten Anfang hatte und du bei der Frage "Im Programmordner speichern" wählst.
- **Speicherung ohne Laufwerksbuchstaben:** Ordner im Programmordner speichert HUMig relativ. Eine USB-Platte darf dadurch an jedem PC einen anderen Buchstaben haben. Die Einstellungen zeigen weiter den vollen Pfad, der Standardordner BACKUPS bleibt leer gespeichert.
- **Nicht erreichbarer Backup-Ordner:** Fehlt das Laufwerk oder ist die Freigabe weg, meldet HUMig das vor dem Start mit Ordner und Grund und sagt, was zu tun ist. Liegt derselbe Ordner jetzt auf einem anderen Laufwerk, steht das als Vorschlag dabei. Das gilt auch für Inventar- und Autopilot-Export.
- **Ordnerrechte-Prüfung:** Die Meldung beim Start nennt den Ordner, in den wirklich gesichert wird. Liegt er außerhalb des Programmordners, sagt sie, dass HUMig dort keine Rechte ändert.
### 💾 Backup
- **"Zugriff verweigert" wird nachgeholt:** Dateien, die das Backup-Konto nicht lesen darf, holt HUMig mit Backup-Recht nach, wenn HUMig als Administrator läuft.
  - Die Meldung nennt, wie viele Dateien so nachgeholt wurden.
  - Verschlüsselte Dateien (EFS) kann nur ihr Besitzer sichern. Die Meldung nennt sie als solche und sagt, dass du dafür als dieser Benutzer anmelden und sichern musst.
- **Genauere Meldungen:** Bei gescheiterten Dateien nennt die Meldung die Ursache (Zugriff verweigert, gesperrt) und, wenn alle im selben Ordner liegen, den Ordner.
- **Desktop-Symbole:** Das Backup merkt sich auch Bildschirmauflösung, Zahl der Bildschirme und Skalierung des Quell-PCs.
### ♻️ Restore
- **Schnellzugriff, Taskleiste und Startmenü:** Diese Windows-Zustandsdateien werden auch bei eingeschaltetem "Neuere Dateien am Ziel nicht überschreiben" zurückgespielt, weil Windows sie am neuen PC selbst sofort neu anlegt.
  - Die vorhandene Datei am Ziel sichert HUMig vorher in den Ordner HUMig-vorher neben ihr, bei jedem Restore in einen eigenen Unterordner mit Datum und Uhrzeit. Die drei neuesten bleiben, ältere löscht HUMig.
  - Gesichert werden die vorhandenen Dateien samt Unterordnern (bei Einträgen für einzelne Dateien nur die Dateien direkt im Ordner). Verknüpfungen betritt und kopiert HUMig nie. Die Sicherung entsteht erst in einem Hilfsordner und wird nach dem Erfolg umbenannt.
  - Gelingt die Sicherung nicht, spielt HUMig diesen Eintrag gar nicht zurück: nichts wird überschrieben und nichts Neues kopiert, die Daten bleiben im Backup. Die Meldung nennt das als Warnung.
  - Der Ordner HUMig-vorher wird bei Backup und Restore nie mitgesichert und nie zurückgespielt.
  - Die Vorschau und die Zusammenfassung nennen diese Dateien eigens.
- **Windows-Einstellungen (USMT):** Ein unvollständiger USMT-Ordner wird übersprungen und mit dem Fehlenden genannt. HUMig nimmt dann den nächsten vollständigen.
  - Ist kein Ordner vollständig, nennt die Meldung alle geprüften Ordner und was dort fehlt, im Backup, im Restore und in den Einstellungen.
  - Die Fehlercodes von LoadState werden erklärt (z. B. 26, 27, 28, 29, 36, 38, 61, 71, 72).
  - Die Meldung nennt den richtigen Ort des Protokolls. Zusätzlich liegt eine Kopie im Backup-Ordner.
  - Die letzten Fehlerzeilen des Protokolls stehen in der Konsole und im Restore-Protokoll.
- **Desktop-Symbole:** Liegen die Symbole noch nicht am Desktop (z. B. weil der Desktop in OneDrive liegt und erst synchronisiert), versucht HUMig die Anordnung jede Minute neu, bis zu 30 Minuten lang, und läuft dabei im Hintergrund.
  - Das Ergebnis steht im Erstanmelde-Protokoll HUMig_FirstLogon.log des Benutzers.
  - Haben Quell- und Ziel-PC eine andere Auflösung, Bildschirmzahl oder Skalierung, steht dort ein Hinweis. Umgerechnet wird nichts.
- **Store-Programme erkannt:** Programme, die als Store- bzw. MSIX-App installiert sind, gelten am Ziel als installiert.
- **Klarere Meldung vor dem Restore:** Sie unterscheidet "Programm konnte nicht installiert werden (Fehler)", "Kein Paket im Katalog - bitte von Hand installieren" und "Programm nicht installiert".
### 📦 Programme installieren
- **Zweite Versuche bei WinGet (nur bei Läufen als SYSTEM):** Bei drei bekannten Fehlern versucht HUMig es von selbst noch einmal, bei Installation und Update. Läufe im Benutzerkonto bekommen keine zweiten Versuche.
  - Andere Installation läuft: HUMig wartet bis zu 10 Minuten, endet früher, sobald Windows Installer frei ist. Die Konsole zeigt "Versuch k von m".
  - Hat ein Programm die volle Wartezeit genutzt und scheitert trotzdem, bekommen die folgenden Programme desselben Laufs nur noch einen Versuch. Das Protokoll nennt den Grund. Der nächste Lauf wartet wieder voll.
  - Archiv nicht entpackbar: zweiter Versuch mit dem Windows-Entpacker.
  - Kein Installer für alle Benutzer: zweiter Versuch ohne diese Festlegung (nur bei der Installation).
  - Gelingt dieser zweite Versuch, zählt das als Erfolg mit Hinweis im Protokoll: ohne Festlegung auf alle Benutzer installiert, am Ziel prüfen, ob das Programm für den Benutzer vorhanden ist.
  - Scheitert auch der zweite Versuch, sagt die Meldung, was als Nächstes zu tun ist.
### 🎨 Oberfläche
- **Restore, Trenner:** Die Grenze zwischen Backup-Liste und Modulen lässt sich verschieben und wird gemerkt.
- **Sichtbarer Griff:** Alle Trennleisten, auch die über der Konsole, haben jetzt einen erkennbaren Griff, der beim Darüberfahren blau wird.
- **Alle und Keine:** Zwei Knöpfe bei den Modulen im Restore haken alle wählbaren Module an bzw. ab. Sie gehen nur bei genau einem markierten Backup.
### ⚠️ Nach dem Update
- **Kopierte Installationen:** Wurde HUMig schon samt Einstellungen kopiert, kommt beim ersten Start die Frage nach dem Backup-Ordner.
- **Windows-Entpacker für WinGet:** Scheitert ein Programm als SYSTEM am Entpacken, setzt HUMig in der WinGet-Einstellung des Systemkontos den Entpacker auf den von Windows. Die Einstellung bleibt danach gesetzt, die alte Datei liegt daneben als settings.json.HUMig-vorher.
### 🚧 Grenzen
- **Neues Windows:** Nicht an einem frischen Windows 11 26H2 als Ziel geprüft.
- **Symbolpositionen:** Bei anderer Auflösung oder Skalierung werden sie nicht umgerechnet, HUMig weist nur darauf hin.
- **Verschlüsselte Dateien:** Dateien mit EFS kann nur der Besitzer sichern.
- **Nachholen mit Backup-Recht:** Es gilt nicht im Benutzer-Modus und nicht für Quellen über das Netz.
- **Fehlender alter Ordner:** Für den Standardordner BACKUPS kommt die Frage auch, wenn er im kopierten HUMig noch fehlt. Bei einem eigenen Unterordner-Namen erkennt HUMig die Kopie nur, wenn es den Rest des Pfads im neuen Programmordner schon gibt, sonst legt HUMig den gespeicherten Ordner wie bisher an. Wurde der Programmordner umbenannt, erkennt HUMig die Kopie nicht und verwendet den gespeicherten Ordner.
- **Update-Skript:** Pull.ps1 kennt die Speicherung ohne Laufwerksbuchstaben für eigene Unterordner noch nicht. Der Standardordner BACKUPS bleibt geschützt, einen eigenen Backup-Unterordner im Programmordner schützt das Update-Skript nicht von selbst.
### ✅ Qualität
- **Tests:** 1024 bestanden.

## v2.1.33 - 2026-11-26
### 🧰 Fremde Werkzeuge
- **WinGet-Modul, Prüfung des Herausgebers:** Auch die von Microsoft signierten Laufzeitdateien des Moduls (WindowsPackageManager.dll, Microsoft.Management.Deployment, winrtact.dll) müssen vom erwarteten Herausgeber stammen.
  - Weicht er ab, lädt HUMig das Modul wie bisher, mit dem Hinweis "Signatur gültig, aber von einem anderen Herausgeber als erwartet".
  - Mitgelieferte fremde Bibliotheken zählen weiter nur mit einer gültigen Signatur.
### ♻️ Restore
- **Module mit Fehlern im Backup:** Ist ein Modulordner nicht ganz lesbar, bleibt das Modul im Restore wählbar und markiert, statt zu verschwinden.
- **Neu laden:** Das Ergebnis der Prüfung der Modulordner merkt sich HUMig bis zum Knopf "Neu laden" im Reiter Restore, auch wenn eine langsame Freigabe die Prüfung abbrechen ließ. Das Fenster wartet dadurch nicht bei jedem Auffrischen der Liste. "Neu laden" prüft die Modulordner neu.
- **Konsole:** Der Hinweis auf im Backup mit Fehlern gesicherte Module steht nur noch einmal in der Konsole, mit gleichem Wortlaut wie im Bericht.
### ✅ Qualität
- **Tests:** 837 bestanden.

## v2.1.32 - 2026-11-26
### 💾 Backup und Restore
- **Module mit Fehlern bleiben wählbar:** Ein Modul, bei dem im Backup einzelne Dateien nicht gesichert wurden (z. B. gesperrt), ist im Reiter Restore wieder sichtbar und angehakt wie ein Modul mit Warnung.
  - Der Name trägt den Zusatz "(mit Fehlern gesichert)" in Warnfarbe, der Tooltip nennt die betroffenen Einträge mit Grund.
  - Das gilt auch für ein Modul, das ein fortlaufendes Backup aus einem früheren Lauf mit Fehlern übernommen hat. Solche Module sind in Backups mit Status OK oder Warnung neu sichtbar, die Spalte Anzahl der Backup-Liste steigt dadurch.
- **Hinweis im Restore-Bericht:** Was im Backup fehlt, fehlt auch nach dem Restore. Bericht, Protokoll und Konsole nennen die betroffenen Module, der Status des Restores ändert sich dadurch nicht.
- **Ohne gesicherte Daten bleibt es ausgeblendet:** Module, von denen keine Datei im Backup liegt (z. B. Ordner nicht lesbar, Quelle nicht erreichbar, alle Dateien gesperrt), und Windows-Einstellungen (USMT) mit Fehler bleiben ausgeblendet.
- **Rückfrage nennt die Module:** Die Rückfrage vor einem Restore aus einem Backup mit Fehlern oder einem abgebrochenen Backup nennt jetzt die gewählten Module mit Fehlern. Backups mit Status OK oder Warnung: keine Rückfrage, kein zusätzlicher Klick.
### ✅ Qualität
- **Tests:** 827 bestanden.

## v2.1.31 - 2026-11-26
### 🧰 Fremde Werkzeuge
- **Feste Versionen:** HUMig lädt PowerShell 7 und das WinGet-Modul nur noch in genau der Version, die mit dem Release geprüft wurde, nie mehr die jeweils neueste.
  - PowerShell 7.6.10 (LTS) für das Lesen als SYSTEM und den Zeitplan, mit Prüfsumme (SHA256).
  - WinGet-Modul (Microsoft.WinGet.Client) 1.29.380, vor dem Laden werden die Signaturen geprüft. Veränderte oder unsignierte Dateien werden erkannt.
  - Neue Versionen kommen nur mit einem neuen Release von HUMig.
- **PowerShell 7 am Ziel-PC:** Eine ältere eigene Kopie von HUMig wird beim nächsten Lesen oder Zeitplan-Anlegen ohne Rückfrage durch die feste Version ersetzt.
  - Scheitert Download, Prüfsumme oder Tausch, bleibt die vorhandene Kopie und der Lauf geht mit ihr weiter (Hinweis im Protokoll). Der nächste Versuch folgt frühestens nach 24 Stunden, damit Suchen und Zeitplan nicht jedes Mal laden.
  - Läuft die Kopie gerade (z. B. der Zeitplan), wird sie erst bei einem späteren Lauf ersetzt.
  - Ein vom Administrator installiertes PowerShell 7 (MSI) wird verwendet und nie verändert.
- **WinGet-Modul:** Die feste Version wird neben einer vorhandenen anderen installiert und geladen.
  - Lässt sich die Signatur nicht prüfen (z. B. fehlende Stammzertifikate, PC ohne Netz), wird das Modul wie bisher geladen, mit Hinweis im Protokoll.
  - Ist eine Moduldatei eindeutig verändert, lädt HUMig die feste Version einmal frisch, prüft sie und tauscht sie gegen die veränderte. Die bisherige Fassung bleibt unverändert unter "Programme\WindowsPowerShell\HUMig-Modulreparatur\alt" liegen.
  - Hilft das nicht, nimmt HUMig eine vorhandene andere Version. Gibt es keine, meldet HUMig den Modulordner und was zu tun ist.
  - Scheitert die Installation der festen Version und ist eine andere da, versucht HUMig es erst nach 24 Stunden wieder. Gelöscht wird nichts.
  - Hinweise zum Modul (Signatur nicht prüfbar, andere Version wird verwendet) stehen im Status der App-Updates und nach "Quelle hinzufügen" bzw. "Quelle entfernen" in der Konsole.
- **Zeitplan:** Der Zeitplan am Ziel-PC lädt nie selbst etwas nach. Welche Modulversion er nimmt, legt HUMig beim Anlegen des Zeitplans fest.
- **USMT-Version:** Einstellungen, Backup-Bericht und Restore-Bericht zeigen die Version des verwendeten USMT.
### ⚠️ Nach dem Update
- **Ziel-PCs mit eigener PowerShell 7 von HUMig:** Beim nächsten "Updates suchen", das als SYSTEM liest, oder beim nächsten Anlegen eines Zeitplans wird die Kopie auf 7.6.10 gebracht (einmaliger Download je PC). Eine neuere Kopie und eine Kopie mit nicht lesbarer Version bleiben unverändert.
- **WinGet-Modul:** Am HUMig-PC und an den Ziel-PCs wird 1.29.380 zusätzlich installiert, sobald "WinGet einrichten", "Updates suchen" oder "Zeitplan anlegen" läuft. Vorhandene Versionen bleiben. "Updates suchen" dauert durch die Signaturprüfung etwa 1 Sekunde länger.
- **Bestehende Zeitpläne** laufen weiter und laden das Modul wie bisher nach Namen, also die höchste installierte Version ohne Prüfung der Signatur. Erst ein neu angelegter Zeitplan nimmt die feste, geprüfte Version. Empfehlung: Zeitpläne nach dem Update einmal neu anlegen.
- **App Installer (WinGet):** bleibt bewusst ohne feste Version. Er wird nur repariert, wenn WinGet fehlt oder nicht läuft, und dann in der Fassung von Microsoft geladen.
### 🚧 Grenzen
- Der NuGet-Anbieter (Voraussetzung für die Installation des Moduls) wird weiter mit Mindestversion von Microsoft geladen.
- Die Prüfung stützt sich auf die Stammzertifikate des PCs. Fehlen sie, gilt die Signatur als nicht prüfbar und das Modul wird wie bisher geladen.
- Die Prüfung erkennt veränderte und unsignierte Dateien. Den Herausgeber der mitgelieferten fremden Bibliotheken (z. B. Newtonsoft.Json) beweist sie nicht: dort zählt nur eine gültige Signatur, egal von wem.
- Geprüft werden nur Dateitypen, die eine Signatur tragen können (Moduldateien, DLLs, Kataloge), keine Hilfe- und Textdateien.
- Ist das WinGet-Modul gesperrt (veränderte feste Version, keine andere), endet "Aktualisieren" für Programme, die nur für einen Benutzer installiert sind, mit der allgemeinen Meldung des Workers, ohne den Ordner und die Abhilfe.
### ✅ Qualität
- **Tests:** 801 bestanden.

## v2.1.30 - 2026-11-26
### 📖 Hilfe
- **Neue Bilder:** Die Bilder in Anleitung, Funktionsübersicht und README zeigen die aktuelle Oberfläche mit allen sechs Reitern und die aktuelle Handy-Ansicht, mit Beispieldaten.
- **Werkzeuge nach Ziel:** Die Anleitung gliedert die Werkzeuge wie die App nach gewähltem PC, mehreren PCs, gewähltem Benutzer, Diagnose, Software und Treiber und ohne Ziel-PC.
- **Begriffe wie in der App:** "Neu laden", "Bericht", "Fortlaufendes Backup", "Abbrechen: <Vorgang>" und die Knöpfe der Rückfragen heißen in der Hilfe wie in der Oberfläche.
- **Neue Abläufe beschrieben:** Anzeige "verbunden mit", Rückfrage bei anderem PC im Feld, Ergebnis in der Statuszeile, Prüfungen beim Update, Signieren mit Abgleich und Zugriffsprotokoll der Fernbedienung.
- **Nur, was die App tut:** Texte zu Vorschau, Vorab-Prüfung, Umzugs-Assistent, Backup mit Fehlern und Erstinstallation sind auf das gekürzt, was die App wirklich macht.
- **Verweise repariert:** Doppelte Sprungmarken in der Anleitung zeigen jetzt auf die richtige Stelle.

## v2.1.29 - 2026-11-26
### 🔐 Rechte
- **Meldungen der Ordnerrechte-Prüfung erscheinen wieder:** Was die Prüfung des Programmordners beim Start feststellt, steht jetzt in der Konsole, zum Beispiel dass HUMig in einem Benutzerprofil liegt oder dass die Prüfung abgeschaltet ist.
  - Bisher gingen diese Meldungen bei jedem Start verloren.
  - An der Prüfung selbst und an ihren Rückfragen ändert sich nichts.
### ✅ Qualität
- **Tests:** 650 bestanden.

## v2.1.28 - 2026-11-26
### 🎨 Oberfläche
- **Kopfzeile in drei Zeilen:** Computer und Benutzer, darunter Verbindung und SID, darunter Backup-Ordner und freier Platz. Lange Namen brechen um statt abgeschnitten zu werden, die Listen darunter sind dadurch höher.
- **Farben nach Bedeutung:** Grün startet den Hauptvorgang eines Reiters, Orange ändert etwas am PC oder an Einstellungen, Rot löscht oder bricht ab, alles andere ist neutral.
- **Dunkle Auswahlfelder:** Auswahllisten passen zum dunklen Fenster, der mit der Pfeiltaste erreichte Eintrag ist deutlich hervorgehoben.
- **Tooltips überall:** Jeder Knopf, jeder Haken und jedes Feld erklärt in einem Satz, was es tut. Gesperrte Knöpfe zeigen ihren Tooltip ebenfalls.
- **Fenster mit Anfasser:** Haupt- und Einstellungsfenster lassen sich rechts unten größer ziehen.
- **Lange Texte brechen um:** Modulnamen, Haken, VM-Namen und Erklärtexte stehen vollständig da, auch bei kleinem Fenster.
### 💾 Backup und Restore
- **Startknopf immer sichtbar:** "Backup starten" und "Restore starten" stehen fest unter der rechten Spalte, der Inhalt darüber scrollt.
- **Abbrechen am Platz des Startknopfs:** Während ein Vorgang läuft, steht in jedem Reiter "Abbrechen: <Vorgang>" dort, wo sonst der Startknopf steht, ein Klick bricht ihn ab wie bisher. Im Leerlauf ist Abbrechen ausgeblendet.
- **Worauf sich ein Reiter bezieht:** Über dem Startknopf steht, welcher Benutzer von welchem PC gesichert wird. Das Restore-Ziel zeigt PC und Benutzer in zwei Zeilen.
- **Knopfreihe im Restore nach Bezug:** zuerst ohne Auswahl, dann "Markiertes Backup:", dann die löschenden Knöpfe.
- **Ausgeblendet statt gesperrt:** "Grosse Dateien ..." erscheint erst nach "Groesse ermitteln", bis dahin steht dort ein kurzer Hinweis. Module, die ein Backup nicht enthält, sind im Restore ausgeblendet.
- **Einheitliche Begriffe:** "Neu laden" liest Listen neu (auch in Softwareverteilung und Treiberverteilung), "Fortlaufendes Backup" ergänzt ein vorhandenes Backup, "Bericht" öffnet den Bericht eines Laufs.
### 🛠️ Werkzeuge
- **Abschnitte nach Ziel:** gewählter PC, mehrere PCs, gewählter Benutzer, Diagnose, Software und Treiber, ohne Ziel-PC. Jeder Knopf steht in dem Abschnitt, auf den er wirkt.
- **Überschriften mit Namen:** Die Überschriften nennen PC und Benutzer und ziehen nach Verbinden, Umschalten und Benutzerwahl nach.
### 🖥️ Server-Backup
- **Knopfreihe nach Bezug:** gewähltes Profil, "Platte:", "Ohne Auswahl:". "Platte einrichten ..." steht am Ende der Plattenzeile.
- **Bildlauf bei kleinem Fenster:** Der obere Teil scrollt, die Knopfreihe unten bleibt immer sichtbar.
- **Kurze Haken:** "Host-Konfiguration sichern" und "Host-System mitsichern (C:, Boot/EFI)", Einzelheiten im Tooltip.
### ❓ Rückfragen
- **Knöpfe mit Verben:** z.B. "Im Hintergrund starten", "Hier in HUMig starten", "Admin-Teile auslassen", "Endgueltig loeschen". Enter, Esc und Schließen wirken wie bisher.
- **Neustart-Frage richtig herum:** Beim Bearbeiten eines Server-Backup-Profils heißen die Knöpfe "Nicht sichern" und "Sichern".
- **Namen in der Rückfrage:** Löschen eines Backups nennt Datum, PC, Benutzer, Größe und Status. Beenden während eines Vorgangs nennt den Vorgang.
### ⚙️ Einstellungen
- **Hinweis zu Speichern:** Die Fußzeile sagt, dass Speichern für Haken und Felder gilt und Knöpfe in den Reitern sofort wirken.
- **Reiter Restore mit Bildlauf:** lange Haken und Erklärtexte brechen um.
### ✅ Qualität
- **Tests:** 649 automatische Tests bestanden.

## v2.1.27 - 2026-11-26
### 📱 Fernbedienung
- **Zugriffsprotokoll abgesichert:** Das Zugriffsprotokoll wird vor jedem Eintrag geprüft und enthält keine eingeschleusten Zeilen oder Steuerzeichen mehr.
  - Kann ein Eintrag nicht sicher geschrieben werden, meldet HUMig das einmal in der Konsole, die Fernbedienung läuft weiter.
### ✅ Qualität
- **Tests:** 601 bestanden.

## v2.1.26 - 2026-11-26
### 🔐 Herausgeber
- **Release signieren zeigt den Abgleich:** Die Bestätigung nennt je Release, ob die Prüfsummen-Datei gleich wie der lokale Stand ist, nicht abgeglichen werden konnte (z. B. andere Version installiert) oder abweicht.
  - Im Normalfall bleibt es bei einer Bestätigung, kein zusätzlicher Klick.
- **Rückfrage nur bei echter Abweichung:** Weicht die Prüfsummen-Datei bei gleicher Version vom lokalen Stand ab, fragt HUMig mit den betroffenen Dateien nach, Standard ist Nein.
  - Nein lässt diese Releases aus und signiert die anderen.
  - Erkennt erst das Signieren selbst eine Abweichung, wird dieses Release nicht ohne Rückfrage signiert. HUMig sagt dann, dass es beim nächsten Start nachfragt.
- **Signieren wird nie verhindert:** Scheitert der Abgleich oder dauert er zu lange, wird wie bisher signiert, die Bestätigung sagt "nicht abgeglichen".
- **Kein zweiter Ablauf:** Ein weiterer Klick auf "Release signieren", während ein Ablauf läuft, meldet "Signieren läuft bereits".
- **Nichts zu signieren:** Werden alle Releases ausgelassen, steht dort eine Hinweiszeile, es wird nichts gestartet.
### ✅ Qualität
- **Tests:** 596 bestanden.

## v2.1.25 - 2026-11-26
### 🛠️ Werkzeuge
- **IP-Adresse ändern prüft das Ergebnis:** Meldet erst nach der Kontrolle am PC, ob Adresse, Gateway und DNS eingetragen sind.
  - Scheitert die Änderung, zum Beispiel weil die Adresse im Netz schon vergeben ist, stellt HUMig den vorherigen Zustand wieder her und sagt es.
  - Kommt nach dem Umstellen auf DHCP keine Adresse vom DHCP-Server, bleibt DHCP eingeschaltet und HUMig warnt.
  - Bricht die Verbindung wegen der neuen Adresse ab und antwortet die neue Adresse auf Ping, meldet HUMig das als Hinweis und zeigt, wo am PC das Ergebnis steht.
  - Ist der PC unter keiner der beiden Adressen erreichbar oder liegt trotz stehender Verbindung kein Ergebnis vor, warnt HUMig. Rot bleibt nur ein Fehler beim Start der Änderung.
- **Konto ohne Kennwort nur nach Rückfrage:** "Profil anderem Konto zuweisen" fragt nach, bevor ein neues lokales Konto ohne Kennwort angelegt wird.
- **Netzwerk "Öffentlich" an einem anderen PC:** Rückfrage, weil danach die Fernwartung abbrechen kann.
- **Warnung beim Entfernen von Administratoren:** erkennt den eingebauten Administrator und die Domänen-Admins jetzt auch umbenannt und in jeder Sprache.
- **Profil zuweisen:** Hinweis auf einen Neustart, wenn die Registry-Datei des Profils geladen blieb.
- **Autologon:** Bei lokalen Konten stimmt die Domäne jetzt auch, wenn der PC über seine IP-Adresse gewählt ist.
- **Druckwarteschlange leeren:** startet abhängige Dienste danach wieder.
- **Systemdateien reparieren:** Ein Rückgabecode ungleich 0 erscheint als Warnung.
### 📦 Softwareverteilung
- **Mindestversion wird nachgeprüft:** Bleibt nach dem Update die alte Version, gilt das Paket nicht mehr als installiert. Schreibweisen wie "1.2.3" und "1.2.3.0" gelten als gleich, eine nicht lesbare Version als "nicht prüfbar".
- **Warnung bei offener Paketablage:** Dürfen normale Benutzer im Paketordner schreiben, steht das in der Rückfrage. Auf FAT- und exFAT-Datenträgern kommt einmal ein Hinweis.
### 🔌 Treiberverteilung
- **Kein "installiert" ohne neuen Treiber:** Hat danach kein Gerät die Paketversion aktiv, zählt der PC als übersprungen. Schreibweisen wie "1.02.0003" und "1.2.3.0" gelten als gleich; ist eine Version nicht vergleichbar, zählen nur die übrigen Geräte.
- **Geräte-Sperre erklärt:** Die Sperre gilt auch für dasselbe Gerät an einem anderen USB-Anschluss oder an einer Dockingstation.
- **Offene Fenster folgen dem Feld Computer:** Steht im Hauptfenster ein anderer PC im Feld, zeigen die offenen Fenster Softwareverteilung und Treiber das an ("im Feld: ..."). Ein Klick auf eine Aktion für den gewählten Computer übernimmt diesen PC und führt sie dort aus; läuft gerade ein Backup oder Restore, fragt HUMig vorher nach.
### 🔄 App-Updates
- **Zeitlimit je Programm:** Der Lauf wartet höchstens 120 Minuten auf ein Programm und macht dann mit dem nächsten weiter, auch im Zeitplan. Ob ein hängender Installer dabei selbst endet, ist beim Lauf als SYSTEM nicht gesichert.
- **Kein zweiter Lauf aus Versehen:** Ein zweiter Klick auf "Aktualisieren", während die Prüfung der laufenden Programme noch läuft, fragt nach.
- **Zeitpläne ehrlich:** Das Fenster "Zeitpläne ansehen" zeigt "Fehler (n)" statt "OK", wenn Programme gescheitert sind.
### 🔍 Restore-Vorschau
- **Zeigt, was nicht zurückkommt:** Benutzer ohne Profil, fehlendes Laufwerk, an den PC gebundene Einstellungen, Browser auf einem anderen PC und abgewählte Zusätzliche Ordner stehen jetzt in der Vorschau.
### 📋 Programm-Katalog
- **Eigene Einträge sicher speichern:** Der Katalog wird über eine Hilfsdatei geschrieben, die Sicherung entsteht nur aus einer lesbaren Datei. Ist die Datei beschädigt, fragt HUMig vor dem Speichern nach.
### 🏠 Status
- **Kein "Alles in Ordnung" ohne Daten:** Konnte eine Quelle nicht gelesen werden, steht eine Warnung da.
- **Server-Backup ohne Lauf:** Ein Profil, das noch nie gelaufen ist, erscheint als Hinweis, nicht als Warnung.
### ⚠️ Nach dem Update
- **Zeitlimit je Programm bei App-Updates:** Neu wartet ein Lauf höchstens 120 Minuten auf ein einzelnes Programm (vorher nur 3 Stunden für den ganzen Lauf bzw. 4 Stunden im Zeitplan). In der App gibt es dafür keine Einstellung; im Zeitplan liest das Skript den Wert ItemTimeoutMin aus config.json im Zeitplan-Ordner, die Datei wird beim erneuten Anlegen des Zeitplans neu geschrieben.
### ✅ Qualität
- **Tests:** 102 neue Tests für Werkzeuge, Software, Treiber und App-Updates.

## v2.1.24 - 2026-11-26
### 🪟 Hauptfenster
- **Anzeige "verbunden mit":** Unter dem Feld Computer steht dauerhaft, mit welchem PC HUMig verbunden ist. Die Statuszeile überschreibt das nicht mehr.
  - Steht im Feld ein anderer Name, zeigt die Anzeige das in Hinweisfarbe: "verbunden mit ... | im Feld: ... (Enter = verbinden)". Der ganze Satz steht im Tooltip.
  - Ist das Verbinden gescheitert, steht dort "nicht verbunden: ..." mit dem Namen des PCs. Wurde ein PC nur gewählt (siehe Werkzeuge), steht "gewählt: ... (nicht verbunden, Benutzerliste leer)".
- **Backup und Restore wirken auf den verbundenen PC:** PC und Benutzer kommen immer zusammen vom verbundenen PC.
  - Bisher konnte ein im Feld getippter, aber nicht verbundener PC mit dem Benutzer des vorher verbundenen PCs gemischt werden.
- **Rückfrage bei anderem PC im Feld:** Startet ein Vorgang, der einen Benutzer braucht, während im Feld ein anderer PC steht, fragt HUMig: Ja = auf dem verbundenen PC ausführen (das Feld wird zurückgesetzt), Nein = nichts tun. Für den PC im Feld: Enter oder Verbinden.
- **Verbinden ohne Durcheinander:** Wird während des Verbindens ein anderer PC gewählt, wird die Antwort des ersten PCs verworfen.
- **Benutzer bleibt gewählt:** Nach dem Restore, nach Profil-Werkzeugen und bei Verbinden auf denselben PC behält HUMig den gewählten Benutzer, soweit es ihn noch gibt.
- **Abbrechen nennt den Vorgang:** Die Rückfrage beim Abbrechen sagt, welcher Vorgang läuft.
### 🧰 Werkzeuge
- **Wie bisher ohne Verbinden:** Werkzeuge, die nur den PC brauchen (z. B. Laufwerke, Remote-PowerShell, Wake-on-LAN, Diagnose), laufen sofort auf dem PC im Feld. Er wird dabei gewählt, die Benutzerliste des vorigen PCs wird verworfen.
- **Rückfrage während Backup und Restore:** Umbenennen, IP-Adresse, Neustart, Profil erneuern, Profil zurückholen, Profilordner umbenennen, Profil anderem Konto zuweisen und Alte Profile löschen fragen während eines laufenden Backups oder Restores "Trotzdem ausführen?", Standard ist Nein.
- **Geräte (AD):** Während eines Backups oder Restores übernimmt "Als Computer übernehmen" nur den Namen ins Feld, verbunden wird nach dem Vorgang.
### 🗑️ Backups löschen
- **Warnung bei benutztem Backup:** Löschen eines Backups, mit dem gerade ein Vorgang arbeitet (Restore, Backup, Prüfen, Vergleichen), fragt mit deutlicher Warnung nach, Standard ist Nein.
- **Warnung beim Start:** Startet ein Vorgang mit einem Backup, das gerade gelöscht wird, kommt ebenfalls eine Warnung mit Standard Nein.
- **Alte löschen:** Wurde der Backup-Ordner gewechselt, seit das Fenster offen ist, löscht HUMig nichts und bittet, das Fenster neu zu öffnen.
- **Unvollständiges Backup:** Die Rückfrage beim Löschen sagt, wenn das Backup unvollständig ist oder gerade geschrieben wird.
### ✅ Qualität
- **Tests:** 62 neue Tests für Ziel und Verbindung.

## v2.1.23 - 2026-11-25
### 🔄 Update
- **Nur geprüfte Dateien:** Ein Update installiert nur noch Dateien, die in der signierten Prüfsummen-Datei stehen.
  - Eine Prüfsummen-Datei mit ungültigen Pfaden oder ohne Hauptprogramm wird abgelehnt, nichts wird verändert.
- **Ehrliche Meldung beim Zurückstellen:** Scheitert das Ersetzen und lassen sich einzelne Dateien nicht zurückstellen, nennt Pull jede Datei mit ihrem Zustand.
  - HUMig startet dann nicht, der nächste Update-Lauf stellt zuerst die bisherigen Dateien wieder her.
- **Abgebrochenes Update nach Laufwerkswechsel:** Wurde ein Update auf einem USB-Laufwerk abgebrochen, stellt der nächste Lauf die Dateien auch dann zurück, wenn das Laufwerk jetzt einen anderen Buchstaben hat.
- **Kein zweites Update gleichzeitig:** Läuft für einen Programmordner schon ein Update, bricht ein zweites mit einer Meldung ab.
- **Kein stilles Zurückstufen:** Wäre die gewählte Version älter als die installierte (z. B. nach einem Wechsel von Kanal Test auf Stabil), fragt das Update nach.
  - Eine ältere Version über "Andere Version" bleibt ohne Rückfrage möglich.
### 🔐 Herausgeber
- **Release signieren mit Abgleich:** Beim Signieren wird die Prüfsummen-Datei mit dem lokalen Stand verglichen, das Ergebnis nennt den Abgleich.
  - Hat der lokale Stand eine andere Version, wird wie bisher signiert, mit Hinweis.
  - Weicht die Datei bei gleicher Version ab, steht das deutlich im Ergebnis.
  - Das Werkzeug `Tools\Sign-HUMigRelease.ps1` zeigt ohne Versionsangabe zuerst die betroffenen Releases und fragt bei einer Abweichung je Release nach.
### 🚀 Start
- **Ordner mit Klammer im Namen:** `Start.cmd` und `Start-Benutzer.cmd` laufen jetzt auch in Ordnern wie "Test (1)" oder mit Apostroph im Namen.
### ⚠️ Nach dem Update
- **Erst ab dem nächsten Update wirksam:** Das Update auf diese Version läuft noch mit dem bisherigen Update-Programm.
### ✅ Qualität
- **Tests:** 45 neue Tests für die Update-Kette.

## v2.1.22 - 2026-11-25
### 🗄️ Server-Backup: Sicherung
- **Abbrechen beendet nur den eigenen Lauf:** Wer abbricht, während HUMig auf eine andere laufende Windows-Sicherung wartet, beendet diese andere Sicherung nicht mehr.
- **Ziel-Platte wird vor dem Start geprüft:** Gehört der Laufwerksbuchstabe nicht mehr zur gewählten Platte, fragt HUMig vor dem Start nach.
  - Im Zeitplan und im Hintergrund läuft die Sicherung weiter und meldet die Abweichung als Warnung in Bericht, Verlauf und Teams.
- **Früher Fehler steht im Verlauf:** Startet eine Sicherung gar nicht erst (Ziel fehlt, VM unbekannt), steht das jetzt als Fehler im Verlauf.
  - Im Zeitplan führen auch unerwartete Fehler vor dem Start zu Verlaufseintrag, Ereignis und Teams-Meldung.
- **Sperrzeit-Warnung zuverlässig:** Die Warnung "Sperrzeit hat begonnen" kommt auch, wenn die Windows-Sicherung laufend Fortschritt meldet.
- **Laufzeit-Schätzung ohne abgebrochene Läufe:** Durch Neustart abgebrochene Läufe verfälschen die erwartete Dauer nicht mehr.
- **Schreibtempo ohne Wartezeit:** Die Zeit, in der HUMig auf eine andere Sicherung wartet, zählt nicht mehr zum Schreibtempo.
- **Keine fremde Version im Verlauf:** Schlägt die VM-Sicherung fehl, trägt HUMig nicht mehr die Version eines früheren Laufs ein.
### 💾 Server-Backup: Platten
- **Auswerfen und Einrichten fragen bei laufender Sicherung nach:** Läuft eine Sicherung auf der Platte, auch im Hintergrund oder als Zeitplan, fragt HUMig vor dem Auswerfen, Offline-Schalten und Einrichten nach.
- **Durchgereichte Platten bleiben unberührt:** Platten, die direkt an eine VM durchgereicht sind, schaltet HUMig nicht mehr online und bietet sie nicht zum Einrichten an.
- **Einrichten mit zwei Fenstern sicher:** Passt die markierte Zeile nicht mehr zur Platte, bricht HUMig ab und löscht nichts.
### 📋 Server-Backup: Profile und Verlauf
- **Keine leere VM-Liste mehr im Profil:** Während VMs und Laufwerke gelesen werden, speichert, plant oder startet HUMig nichts.
  - Ist die Liste nicht lesbar, bleibt beim Speichern die gespeicherte Auswahl unverändert.
- **Beschädigte Dateien werden nicht mehr überschrieben:** Ein beschädigter Verlauf, beschädigte Profile oder Plattenwerte werden mit Datum im Namen beiseitegelegt und gemeldet, danach beginnt HUMig neu.
  - Eine gerade gesperrte Datei wird nie überschrieben.
- **Zeitpläne nach Umbenennen sichtbar:** Nach dem Umbenennen eines Profils zeigt der Reiter dessen Zeitpläne weiter an. Beim Löschen eines Profils nennt die Rückfrage die Zeitpläne, die bestehen bleiben.
- **Neuere Einstellungen bleiben erhalten:** Profilfelder aus einer neueren HUMig-Version gehen beim Speichern nicht mehr verloren.
### ✅ Qualität
- **Tests:** 67 neue Tests für das Server-Backup.

## v2.1.21 - 2026-11-25
### 🪟 Hauptfenster
- **Statuszeile zeigt das echte Ergebnis:** Nach einem Vorgang steht dort z. B. "Backup erfolgreich", "Backup mit Warnungen" oder "Restore mit Fehlern", passend gefärbt: grün nur bei Erfolg, gelb bei Warnungen, rot bei Fehlern, zu wenig Platz und Abbruch.
  - Bisher stand grün "fertig", auch wenn das Ergebnis Fehler oder Warnungen hatte.
  - Verbindet HUMig danach neu (nach dem Restore), bleibt das Ergebnis vorn in der Statuszeile stehen.
  - Fortschrittsbalken und Laufzeit bleiben am Ende nicht mehr auf einem Zwischenstand stehen.
### 💾 Backup
- **Nicht erreichbare Quelle ist ein Fehler:** Ist der PC, die Freigabe oder der Profilordner nicht lesbar, meldet das Backup "Quelle nicht erreichbar" mit Grund. Die Ordner darunter gelten nicht mehr als "nicht vorhanden".
  - Was trotzdem erreichbar ist, wird weiter gesichert.
  - Der Profilordner wird nur geprüft, wenn ein gewähltes Modul Daten des Benutzers sichert. Ist er vorhanden, aber nicht auflistbar, ist das eine Warnung.
  - Ordner, die es am PC wirklich nicht gibt, bleiben wie bisher "nicht vorhanden". Ein Ordner, der wegen fehlender Rechte nicht erreichbar ist, steht als Warnung "nicht lesbar" im Modul; das Modul bleibt im Restore wählbar. Ist in einem Modul gar nichts lesbar (z. B. ganzes Profil gesperrt), ist das Modul ein Fehler.
- **Gescheiterte Anmeldung an der Freigabe steht im Ergebnis:** als Warnung, nicht mehr nur als Zeile im Protokoll.
- **Windows-Einstellungen (USMT) nur mit neuem Stand OK:** Erzeugt ScanState keinen neuen Stand, meldet das Backup eine Warnung mit dem Datum des vorhandenen alten Stands. Der alte Stand bleibt im Restore wählbar, ein Restore spielt ihn ein. HUMig löscht ihn dafür nicht vorher.
  - Scheitert beim Fernzugriff die Kopie von USMT zum PC oder zurück, wird das gemeldet, statt einen alten Stand als neues Ergebnis zu nehmen.
  - Gibt es gar keinen USMT-Stand, ist das wie bisher ein Fehler. Ebenso, wenn der vorhandene Stand unvollständig ist (z. B. nach einer abgebrochenen Rückkopie vom PC); ein solcher Stand bleibt auch in den folgenden Läufen unbrauchbar, bis ein neuer entsteht.
- **WLAN-Profile:** Meldet der Export einen Fehler oder lässt sich ein Profil nicht ins Backup kopieren, ist das Ergebnis eine Warnung. Gibt es am PC keine gespeicherten WLAN-Profile, steht "keine WLAN-Profile gefunden", ohne Warnung.
- **Prüfung nach dem Backup:** Konnte der Vergleich nicht laufen, war die Quelle nicht erreichbar oder waren die Dateien der Stichprobe nicht lesbar, steht "Prüfung nicht möglich" mit Grund und das Backup endet mit Warnung, statt "vollständig" zu melden.
  - Gibt es keine geeignete Datei für die Stichprobe (nur sehr große oder gerade geänderte Dateien) oder ist die Robocopy-Zusammenfassung auf einem Windows in anderer Sprache nicht auswertbar, steht nur ein Hinweis im Protokoll.
### ♻️ Restore
- **Windows-Einstellungen (USMT) mit eigenem Ergebnis:** LoadState steht jetzt als eigene Zeile im Ergebnis und im Bericht. Code 0 ist OK, Code 3 (Teil übersprungen, Rest übernommen) eine Warnung, jeder andere Code ein Fehler mit Erklärung.
  - USMT nicht gefunden, kein USMT-Stand im Backup oder eine gescheiterte Kopie zum Ziel-PC sind ebenfalls Fehler.
  - Bricht LoadState mit einer Ausnahme ab, laufen die übrigen Module weiter und der Bericht entsteht trotzdem.
- **Zielbenutzer ohne Profil:** Die Benutzer-Module werden wie bisher ausgelassen und die Computer-Module zurückgespielt. Neu steht ein Fehler im Ergebnis, der die ausgelassenen Module nennt.
- **Benutzer-Registry und Anmelde-Aktionen:** Ist die Registry des Zielbenutzers nicht verfügbar, obwohl ein gewähltes Modul sie braucht, oder lässt sich die Aufgabe für die nächste Anmeldung nicht einrichten, steht eine Warnung im Ergebnis.
  - Netzwerkdrucker und Symbolpositionen melden dann nicht mehr "OK, wird bei der Anmeldung ...", sondern eine Warnung zum Nachholen.
- **Nacharbeiten:** Ein Nach-Skript, das nicht ausgeführt wurde oder abbrach, ist ein Fehler im Ergebnis, ein nicht gefundenes Nach-Skript eine Warnung. Eine Ausnahme in den Nacharbeiten beendet den Restore nicht mehr ohne Bericht.
- **Kontrolle nach dem Restore:** War die Kontrolle bei einem Ordner nicht möglich, ist dieser Ordner eine Warnung. Der Schlusstext nennt nur noch, wie viele Ordner wirklich kontrolliert wurden.
- **Treiber:** pnputil wird ausgewertet. Erfolg, "Neustart nötig" und "kein passendes Gerät bzw. schon neuerer Treiber" sind OK, andere Ergebnisse und eine unvollständige Kopie zum Ziel-PC eine Warnung.
- **Schriftarten:** Lassen sich Schriftarten nicht kopieren, ist das Ergebnis eine Warnung mit den Dateinamen.
### 🧩 Programm-Module
- **Dienste nicht wieder gestartet:** Lässt sich ein gestoppter Dienst nach Backup oder Restore nicht wieder starten, steht eine Warnung im betroffenen Modul.
### ⚠️ Nach dem Update
- **Mehr Warnungen und Fehler als bisher:** Backups und Restores, die bisher "OK" meldeten, können jetzt Warnung oder Fehler zeigen. Der Fehler war vorher auch schon da, er wurde nur nicht gemeldet.
  - Geplantes Backup: Die Teams-Meldung kommt dann als Warnung bzw. Fehler.
  - Aufbewahrung im Zeitplan: Sie läuft nur nach einem Backup mit OK oder Warnung. Endet ein Lauf mit Fehler, werden in diesem Lauf keine alten Backups gelöscht.
  - Ein Backup mit Fehler wird im Restore nicht vorausgewählt, Module mit Fehler fehlen in der Restore-Auswahl.
  - Der Umzugs-Assistent geht nach einem Backup mit Fehler nicht zum nächsten Schritt.

## v2.1.20 - 2026-11-25
### 📱 Handy-Fernbedienung
- **Push-Schlüssel wieder anlegbar:** Der Schlüssel für Push-Meldungen ans Handy entsteht jetzt nur im Speicher und wird wie bisher geschützt in der eigenen Datei abgelegt.
  - Bisher blieb im Windows-Konto ein Schlüssel ohne Namen zurück, danach scheiterte jedes neue Anlegen, z. B. nach dem Löschen der Push-Datei, und Push-Meldungen waren nicht verfügbar.
### 🔄 App-Updates
- **"Zeitpläne ansehen ..." hängt nicht mehr:** Hatte der Zeitplan auf dem PC schon einmal ein Protokoll geschrieben, rechnete der PC beim Lesen endlos mit voller Last. Jetzt kommt das Ergebnis mit den letzten 80 Protokollzeilen sofort.
### 🛠️ Werkzeuge
- **Autologon abschalten löscht das Kennwort wirklich:** Beim Abschalten wird das gespeicherte Kennwort entfernt. Bisher blieb ein leeres Kennwort gespeichert und der Status meldete weiter "als LSA-Geheimnis gespeichert".
### ⚠️ Nach dem Update
- **Autologon einmal erneut abschalten:** Wer Autologon mit einer früheren Version abgeschaltet hat, schaltet es einmal erneut ab, damit das leer gespeicherte Kennwort entfernt wird.

## v2.1.19 - 2026-11-01
### Restore
- **Zusaetzliche Ordner an einen anderen Ort zurueckspielen:** neuer Knopf *Ziele der Zusaetzlichen Ordner ...* im Reiter Restore (nur bei Backups mit Zusaetzlichen Ordnern, mit Statuszeile) - je Ordner Originalpfad, neues Ziel (eintippen oder Ordnerauswahl am Ziel-PC, neuer Ordner moeglich) oder auslassen; Hinweise in Farbe (Laufwerk fehlt, Pfad ungueltig, Systemordner); die Rueckfrage beim Start nennt die geaenderten Ziele, das Protokoll "-> neues Ziel" bzw. "ausgelassen". Kopiert wird wie bisher (Robocopy mit Threads, Kontrolle auf fehlende Dateien); die Schutzregeln (Systemordner, OneDrive) gelten auch fuer gewaehlte Ziele
- Ordnerauswahl startet beim bisherigen Ziel (naechster vorhandener Ordner darueber)
### Server-Backup
- **Fehlgeschlagene VMs werden genannt** (Praxisfall R770, wbadmin Exitcode -4): gesichert/nicht gesichert wird je VM aus der wbadmin-Zusammenfassung gelesen - Teams/Mail zeigen "NICHT gesichert: VMs: ...", Verlauf und Bericht zaehlen nur wirklich gesicherte VMs (bisher standen alle gewaehlten VMs unter "Gesichert"); der Bericht hat eine eigene Zeile fuer nicht gesicherte VMs
- Gruende aus dem Fehlerprotokoll der Windows Server-Sicherung (Backup_Error-*.log) stehen direkt im Protokoll und im Bericht-Hinweis (nur die aussagekraeftigen Zeilen); typische Codes fuer "Quelllaufwerk/Schattenkopie waehrend des Laufs verloren" (0x80070015, 0x800701B1 ...) werden gedeutet
- "ca. ... GB auf die Platte geschrieben" in der Lebenszeichen-Zeile zaehlt nur noch Zunahmen - verwirft Windows waehrend des Laufs aeltere Versionen, sprang der Wert bisher zurueck bzw. verschwand
- **Sperrzeit im Profil** (Bearbeiten ...): z.B. "Sa 23:45 - So 18:00 iPACK-Sicherung" oder "taeglich 22:00 - 06:00" - Warnung beim Start und beim Planen, wenn ein Lauf nach den bisherigen Laufzeiten hineinragt; Protokollzeile, wenn die Sperrzeit waehrend eines Laufs beginnt; Bericht nennt sie nach einem Fehler als wahrscheinliche Ursache
- **Andere geplante Sicherungen im Laufzeitraum:** auch beim sofortigen Start (Oberflaeche/Hintergrund) und im Zeitplan-Lauf - Warnung, wenn eine andere Sicherungsaufgabe (Suchwoerter der Zeitplan-Pruefung) waehrend des erwarteten Laufs startet; nach einem Fehler nennt der Bericht die Aufgabe, die waehrenddessen gestartet ist
- **Fremde Schattenkopie / Schattenkopie-Speicher auf USB:** Warnung, wenn eine Schattenkopie eines Quelllaufwerks gerade eingebunden ist (andere Sicherung liest daraus), Hinweis, wenn der Schattenkopie-Speicher eines Quelllaufwerks auf einer USB-/Wechselplatte liegt (Praxisfall R770: D: -> W: der Wochenendsicherung) - HUMig aendert diese Zuordnung nie
- Restore-Dialog: markierte Zeile bleibt dunkel lesbar
- Laufzeit-Schaetzung fuer Sperrzeit und Zeitplan-Pruefung vorsichtiger und einheitlich: laengster der letzten 5 Laeufe (auch abgebrochene) bzw. Groesse / langsamstes gemessenes Tempo, ohne Verlauf 6 h - der R770-Fall (Start Fr 08:26, 44 h) wird jetzt vorher gewarnt
- "Sa 22:00 - 06:00" (Bis vor Von, ohne Bis-Tag) gilt bis zum naechsten Morgen; Zeitplaene mit Wiederholung, Wochenabstand und Ablaufdatum werden richtig vorausberechnet, nicht auswertbare Ausloeser als "nicht pruefbar" gemeldet
- Kann eine Pruefung nicht laufen (Aufgabenplanung/Schattenkopien nicht lesbar), steht "nicht pruefbar" in der Rueckfrage statt stillem "alles frei"; am Host zaehlt auch das Systemlaufwerk als Quelle
- VMs ohne eindeutiges Ergebnis in der wbadmin-Ausgabe stehen als "Ergebnis unklar" (Teams/Mail/Bericht) statt als fehlgeschlagen; bei Abbruch/Neustart gilt keine VM als gesichert
- Zeitangaben in Warnungen immer mit deutschem Wochentag (z. B. "Sa 31.10. 23:45"); Vorab-Pruefung mit Warte-Cursor
- Restore-Ziele: reservierte Namen (CON, NUL, COM1 ...) und Punkt/Leerzeichen am Ende abgelehnt, gleiches Ziel fuer mehrere Ordner und Ziel im Backup-Ordner gewarnt, Ziel im Profil eines anderen Benutzers im Protokoll vermerkt
### Doku
- Einstieg: neue Situation *Grosse Datenmengen umziehen* mit Ablaufgrafik; Anleitung: Abschnitt *Zusaetzliche Ordner an einen anderen Ort zurueckspielen*

## v2.1.18 - 2026-10-30
### Allgemein
- **Meldungen und Rueckfragen im HUMig-Design:** alle Hinweis-, Fehler- und Ja/Nein-Fenster (ueber 190 Stellen) erscheinen jetzt dunkel wie das Hauptfenster statt als Windows-Standardbox - Enter loest den hell umrandeten Knopf aus (bei Warnungen mit Ja/Nein immer *Nein*), Esc schliesst wie Nein/Abbrechen, Strg+C kopiert Titel und Text, lange Texte bekommen einen Scrollbalken; Rueckfall auf die Windows-Box nur vor dem Aufbau des Hauptfensters; die Ordnerrechte-Rueckfragen und die beiden Pfad-Eingaben (Zusaetzlicher Ordner, Pfad ausschliessen per Rechtsklick) ebenfalls im HUMig-Design
### Server-Backup
- **Wartefenster beim Start im Hintergrund:** direkt nach dem Start zeigt ein Fenster "Bitte warten", waehrend HUMig bis zu 60 s prueft, ob die Sicherung anlaeuft; es wechselt auf gruen "Sicherung laeuft - du kannst dich jetzt abmelden" (oder nennt rot den Grund, wenn die Aufgabe sofort endete) - bisher stand das nur spaet in der Konsole

## v2.1.17 - 2026-10-29
- Startbildschirm geaendert.

## v2.1.16 - 2026-10-16
### Werkzeuge / Geraete (AD)
- **Online-Check als Vorauswahl:** im Ergebnisfenster "Online uebernehmen" (nur erreichbare PCs bleiben angehakt) und "Markierte uebernehmen" (nur markierte Zeilen) - danach direkt die naechste Aktion waehlen, statt die PCs erneut aus der AD-Liste herauszusuchen; geschlossener Geraete-Dialog oeffnet sich mit genau dieser Auswahl
### App-Updates
- WinGet-Codes 0x8A150030 (Deinstallation der alten Version fehlgeschlagen, z. B. Blender) und 0x8A150049 (MSI-Installation fehlgeschlagen, z. B. Arduino IDE) auf Deutsch, auch im Zeitplan
- Ist ein Programm beim Beenden schon weg (Kind eines gerade gestoppten Dienstes, z. B. veyon-server.exe), heisst es "schon beendet (mit dem Dienst)" statt "nicht beendbar"

## v2.1.15 - 2026-10-16
### App-Updates
- **Verbindungsabbruch zum Ziel-PC:** bereits gemeldete Ergebnisse (aktualisiert, uebersprungen, Fehler) bleiben erhalten - bisher zaehlten dann alle Programme des PCs als Fehler ("nicht ausgefuehrt: kein Ergebnis"); die Meldung nennt jetzt den Verbindungszustand und dass eine am PC gestartete Aufgabe dort weiterlaeuft (z. B. wartet eine UAC-Abfrage beim Benutzer)
- **Lebenszeichen ueber die Fernsitzung:** waehrend langer Wartezeiten am Ziel-PC schickt HUMig alle 60 s eine stille Zeile, damit WinRM/Firewalls die Verbindung nicht als tot abraeumen
- **Bereich unbekannter Pakete:** Programme ohne erkennbaren Deinstallations-Eintrag laufen zuerst fuer alle Benutzer (als SYSTEM) und wandern erst ins Benutzerkonto, wenn WinGet sie dort nicht findet - maschinenweite Installer unter anderem Namen (Visual C++ "v14" vs. "2015-2022", ASP.NET Core; Codepruefung B61) warteten sonst im Benutzerkonto 15 min auf eine UAC-Bestaetigung
- Store-Apps, die weder fuer alle Benutzer gefunden noch im Benutzerkonto aktualisiert werden koennen, melden das als Store-App statt "nicht gefunden" (Codepruefung B60, in beide Richtungen - z. B. GeoGebra Classic, neues Outlook); kein zweiter SYSTEM-Versuch fuer Pakete, die schon aus dem SYSTEM-Lauf kamen
- WinGet-Code 0x8A15005C (Archiv des Installers nicht entpackbar, z. B. paint.net) und 005B/005E auf Deutsch - auch im Zeitplan (Codepruefung B66)
- Laeuft ein Programm im selben Lauf ein zweites Mal (z. B. nach dem SYSTEM-Versuch im Benutzerkonto), gilt bei einem Verbindungsabbruch nicht mehr das ueberholte erste Ergebnis (Codepruefung B65)
### Allgemein
- **Anleitung (F1 / Knopf)** oeffnet die Online-Anleitung auf GitHub Pages (immer der neueste Stand); ohne Erreichbarkeit wie bisher die Fassung zur Version bzw. die lokale Kopie

## v2.1.14 - 2026-10-16
### App-Updates
- **"liess sich nicht beenden" trotz erfolgreichem Beenden behoben** (Praxistest 2.1.13): die Protokollzeilen des Beenden-Schritts zaehlten faelschlich als noch laufende Prozesse - das Update wurde uebersprungen und die Zeilen fehlten im Log
- **Neustart-Liste repariert (Codepruefung B58):** musste ein Paket ersatzweise im Benutzerkonto installiert werden (z. B. WSL), wurden vorher beendete Programme und gestoppte Dienste nicht mehr neu gestartet - ohne Fehlermeldung
- **Store-/MSIX-Apps (Codepruefung B57):** die .NET Desktop Runtime wird wieder dem Eintrag "Microsoft Windows Desktop Runtime" zugeordnet und fuer alle Benutzer aktualisiert; scheitert ein Paket im Benutzerkonto mit einem internen WinGet-Fehler (meist Store-Apps), versucht HUMig es einmal fuer alle Benutzer als SYSTEM; die Meldung nennt jetzt den Store-Hintergrund
- **App Installer wird nie ueber App-Updates aktualisiert** (auch nicht im Zeitplan): sein Update tauscht winget mitten im Lauf aus - er aktualisiert sich selbst ueber den Microsoft Store
- Ordner namens WindowsApps gelten nie als Programmordner (Ergaenzung zu B54, auch AppData\Local\Microsoft\WindowsApps)

## v2.1.13 - 2026-10-16
### App-Updates
- **Laufende Programme an anderen PCs:** vor dem Aktualisieren prueft HUMig auch an entfernten PCs, ob ein Programm laeuft, und fragt je Programm: *Beenden, danach neu starten* (hart beendet - aus der Ferne laesst sich kein Fenster schliessen; Dienste werden gestoppt; danach startet HUMig beides wieder, Programme im Konto des Benutzers, falls noch angemeldet), *Nicht aktualisieren* oder *Trotzdem aktualisieren*. Laesst sich ein Programm nicht beenden, wird es nicht aktualisiert. Bisher lief der Installer trotzdem und brach z. B. bei Greenshot ab - teils mit halb entferntem Programm
- **Zeitplan:** Programme, die gerade in einer Benutzersitzung laufen, werden ausgelassen ("uebersprungen - laeuft") und beim naechsten Lauf erneut versucht; Zusammenfassung nennt die Anzahl
- **Fernsitzung mit Ausfuehrungsrichtlinie Bypass nur fuer die Sitzung:** PCs ohne Richtlinie (Windows-Standard *Restricted*) scheiterten beim Einrichten des WinGet-Moduls ("PackageManagement konnte nicht geladen werden") - die Einstellung des PCs bleibt unveraendert
- **Schutz beim Beenden (Codepruefung B50):** als Programmordner gelten nie der Windows-Ordner (samt Unterordnern - manche Deinstallations-Eintraege zeigen auf System32), Programme/Common Files/ProgramData/Laufwerk, Benutzer-, Profil- und AppData-Wurzeln; Prozesse und Dienste aus dem Windows-Ordner fasst HUMig nie an - auch am eigenen PC und im Zeitplan
- Programmnamen mit `[`/`]` brechen die Erkennung nicht mehr ab (Vergleich ohne Platzhalter, B51); neu gestartete Programme laufen im Programmordner (B52); abhaengige Dienste werden mit gestoppt und danach wieder gestartet (B53); Neustart prueft die Anmeldung per SID; auch Downloads, Desktop, Dokumente, OneDrive und WindowsApps gelten nie als Programmordner (B54), Rueckfall auf `windir`, wenn `SystemRoot` fehlt (B55), getrennte Neustart-Eintraege je Benutzer-SID (B56)
- WinGet-Codes auf Deutsch: 0x8A15010C (abgebrochen - meist lief das Programm noch, evtl. unvollstaendig), 010B, 010E, 0105, 0107, 0108 (auch im Zeitplan, dort zusaetzlich 010D, 0103); englische Meldungen "No packages matched ..." (kein installiertes Paket - evtl. nur Dateireste, neu installieren) und "error occurred while connecting to the catalog" (Quelle nicht erreichbar)
### Backup / Server-Backup
- Waehrend des Mehrfach-Loeschens bleiben *Loeschen* und *Alte loeschen* gesperrt, auch wenn ein anderer Vorgang endet; *Alte loeschen* lehnt dann ab (Codepruefung B48)
- "Protokoll des Laufs anzeigen" bei einem in HUMig gestarteten Lauf (ab 2.1.12) oeffnet den Bericht statt eines frueheren Zeitplan-Protokolls (Codepruefung B49)
### Doku
- README, Funktionen und Anleitung auf Stand 2.1.12/2.1.13

## v2.1.12 - 2026-10-16
### Backup / Restore
- **Mehrere Backups auf einmal loeschen:** in der Backup-Liste (Reiter Restore) mit Strg/Umschalt+Klick mehrere markieren, dann *Loeschen (n)*: eine Rueckfrage mit Anzahl, Groesse und Namen, Archive und laufende Backups werden ausgelassen, Ergebnis je Backup. Die anderen Knoepfe (Bericht, Pruefen, Vergleichen, Suchen, Archiv, Geloeschte leeren, Restore) gehen nur mit genau einem markierten Backup
- **Backup-Ordner eintippen:** das Feld nimmt einen Pfad an (auch `\\server\freigabe\...`), Enter uebernimmt, Esc verwirft; fehlt der Ordner, fragt HUMig, ob er angelegt werden soll. Ist die Freigabe nicht erreichbar, sagt das die Meldung
- Einstellungen: unerreichbare Freigabe ergibt jetzt die Meldung "nicht erreichbar" statt "ungueltiges Format" (z. B. PC ohne Admin-Freigaben C$/D$) - es wird nichts gespeichert
- **Fehlende Programme:** Browser-Web-Apps (Edge/Chrome, im Backup als *WebApp* vermerkt) stehen getrennt mit Art *Web-App*; Office-Add-ins eines installierten Programms (z. B. "LogiOptionsPlusExcelAddin" zu "Logi Options+") werden nicht mehr als fehlend gezeigt
- Kontrolle nach dem Restore nennt Teile, die wegen einer Verknuepfung im Zielprofil ausgelassen wurden; die Meldung zu einer Verknuepfungskette nennt das Endziel
- Rechte der Backup-Ordner: in einem Schritt gesetzt (.NET, icacls nur noch als Rueckfall); zusaetzliche Konten, die nicht von HUMig sind, stehen im Protokoll ("zusaetzlich (nicht von HUMig, bleibt)"). Fremde Verweigern-Eintraege loesen ein Neusetzen aus
- Lange Pfade mit Praefix `\\?\UNC\` gelten als Netzwerkfreigabe, `\\?\C:` als lokal (Codepruefung B40/B41)
### Server-Backup
- **Protokolle lesen ohne Ordner:** neuer Knopf *Protokolle ...* - Liste aller Protokolle im Tool-Ordner (Zeitplan/Hintergrund als SYSTEM, VM-Export, wbadmin-Ausgaben), *Anzeigen* als Tabelle (Zeit, Stufe, Meldung) mit Filter und *Neu laden* fuer laufende Vorgaenge. Im Verlauf: Rechtsklick -> *Protokoll des Laufs anzeigen*
- **Versionen auf der Platte:** HUMig vergleicht die Zahl der Versionen vor und nach dem Lauf. Hat Windows aeltere Versionen verworfen (Schattenkopie-Speicher zu klein oder Platte voll), wird der Lauf zur Warnung mit Abhilfe (`vssadmin resize shadowstorage ...`). Bericht: Versionen, Speicher fuer aeltere Versionen und Abschnitt "Warum die Platte fast leer aussieht"
- **Neuer Knopf *Speicher fuer Versionen ...*:** erhoeht den Speicher fuer aeltere Versionen (Schattenkopien) der Ziel-Platte auf 50 % - mit Rueckfrage (jetziger und neuer Wert, genauer `vssadmin`-Befehl). Nur erhoehen, nie verkleinern (wuerde Versionen verwerfen), nie auf dem Systemlaufwerk, nicht waehrend ein Server-Backup laeuft; Ergebnis wird nachgelesen und gemeldet
- **Schreibtempo:** MB/s in Bericht, Verlauf und Teams-Karte; Hinweis, wenn ein Lauf deutlich langsamer ist als fruehere Laeufe des Profils (USB 2.0?)
- Teams-Karte eines in HUMig gestarteten Laufs: Rotations-/Archiv-Erinnerungen wie beim Zeitplan
- Versions-Zeitpunkte: die wbadmin-ID ist UTC - Anzeige, Karte und Pruefung jetzt in Ortszeit (bisher 2 h verschoben)
- Codepruefung (B42-B47): ein gestoertes `wbadmin get versions` nach dem Lauf loest keinen falschen "Versionen verworfen"-Alarm mehr aus (Vergleich nur bei gueltig gelesener Liste); liegt der Schattenkopie-Speicher auf einem anderen Laufwerk, aendert der Knopf nichts und sagt das; "Protokoll des Laufs anzeigen" findet das Protokoll ueber den Verlaufseintrag (bei aelteren Laeufen das zuletzt vorher gestartete, auch bei verzoegertem Start); Schreibtempo nur ueber die eigentliche Sicherung (ohne Pruefen, Host-System, Export, Warten); waehrend des Mehrfach-Loeschens sind Liste und Backup-Knoepfe gesperrt; Volume-GUID-Pfade gelten als lokal

## v2.1.11 - 2026-10-15
### Backup
- **Rechte der Backup-Ordner:** jeder Backup-Ordner auf einem lokalen Laufwerk bekommt eigene Rechte - egal ob im HUMig-Ordner oder auf einer USB-Platte: Vererbung aus, Vollzugriff SYSTEM, Administratoren und das ausfuehrende Konto, dazu der gesicherte Benutzer (Admin-Backup: lesen, Benutzer-Modus: aendern). Stimmen die Rechte schon (fortlaufendes Backup), schreibt HUMig nichts. Netzwerkfreigaben (UNC, Netzlaufwerk) bleiben unveraendert - dort waeren SYSTEM/Administratoren die Konten des Dateiservers; wer lesen darf, regeln die Rechte der Freigabe. Bisher erbte ein Backup ausserhalb von `BACKUPS` die Rechte des Ziels (z. B. lesbar fuer alle Benutzer einer USB-Platte). Neue Einstellung `Backup.ExtraReadGroup` (settings.json, Name oder SID): diese Gruppe darf alle Backups lesen (z. B. Techniker ohne Adminrechte). Kennt das Ziel keine Rechte (FAT32/exFAT) oder scheitert das Setzen: Warnung im Protokoll, das Backup laeuft weiter. Entra-ID-Konten (S-1-12-1) werden jetzt ebenfalls berechtigt
### Server-Backup
- Teams-Karte: Rotations-/Archiv-Erinnerungen stehen nur noch als Zeile auf der Karte, die Farbe bleibt gruen (bisher orange). Ein auffaelliger Plattenzustand einer anderen Platte faerbt weiter orange
- Teams-Karte: "Hinweis: Hinweis: ..." (doppelter Praefix, z. B. bei offline gesicherten VMs) behoben
- Lange Sicherungen: alle 30 min eine Logzeile "laeuft noch (Phase) - seit ..., zuletzt gemeldet xx %, ca. xx GB auf die Platte geschrieben", auch wenn wbadmin lange nichts ausgibt

## v2.1.10 - 2026-10-15
### Restore
- **Verknuepfungen im Zielprofil:** vor dem Zurueckkopieren in ein Benutzerprofil (als Administrator) prueft HUMig Zielordner, Ordner darueber und - nur Ordner, die es im Backup gibt - darunter auf Junctions/symbolische Links - jede Verknuepfung zaehlt, auch mit Ziel im Profil (sonst per Kette umgehbar). Zielordner selbst betroffen: Modul nicht zurueckgespielt (Fehler); darunter: nur dieser Ordner ausgelassen (Warnung). Windows-eigene Verknuepfungen stoeren nicht (nie im Backup). Bei einer gewollten Ordner-Umleitung per Verknuepfung sagt die Meldung, wohin von Hand zu kopieren ist. Gilt lokal und per Fernzugriff, nicht im Benutzer-Modus
- Restore (Ordner und Browser): nach dem Kopieren erneute Pruefung auf Verknuepfungen (Warnung, falls waehrend des Restores eine entstanden ist)
- Lesezeichen schreiben: kann eine Freigabe `File.Replace` nicht (manche NAS), alte Datei beiseite - neue an ihren Platz - alte loeschen; scheitert es, kommt die alte zurueck
- **WLAN-Profile** auf einem PC ohne WLAN-Adapter: nur ein Hinweis statt "fehlgeschlagen" je Profil
- USMT LoadState **Code 3** wird erklaert (Teil uebersprungen, Rest uebernommen)
- **Fehlende Programme:** ein Programm in anderer Schreibweise/Variante (z. B. "7-Zip (x64)" vs. "7-Zip (x64 edition)") gilt ueber die Katalog-Erkennung als installiert - nur bei gleichem erkannten Produkt (Revit fehlt weiter, wenn nur AutoCAD da ist); neues Katalog-Feld `DetectFamily` (z. B. Acrobat Reader/Pro) schaltet das ab. Programme mit Katalog-Eintrag werden nur noch ueber den Katalog verglichen (die Namens-Regel "gleicher Name ohne Version" gilt nur ohne Eintrag - "Python Launcher" verdeckt Python 3.12 nicht mehr); Python-Erkennung auf Hauptversion (3.12) beschraenkt; WinGet "kein passendes Update" bzw. "schon installiert" beim Installieren = *bereits installiert* statt Fehler
### Server-Backup
- Abbruch-Erkennung: eine unterbrochene Pruefung (`laufend_*.json.pruefe`) wird nach 10 min wieder ausgewertet, statt liegen zu bleiben

## v2.1.9 - 2026-10-15
### Server-Backup
- **Im Hintergrund sichern (Abmelden moeglich):** "Server-Backup starten" fragt, wo die Sicherung laufen soll. *Ja* = HUMig legt eine einmalige Aufgabe `\HUMig\Server-Backup - <Profil> - sofort <Datum Uhrzeit>` als SYSTEM an und startet sie sofort - ohne Zeitpunkt (startet nie von selbst noch einmal), ohne Nachhol-Start, Zeitlimit 72 h. Gesichert wird die Auswahl der Oberflaeche auf genau die gewaehlte Platte (neu: `-DiskLabel`, nie eine andere Platte des Profils). Verlauf, Teams, Abbruch-Erkennung wie beim Zeitplan. HUMig prueft bis 60 s, ob die Sicherung anlaeuft, und zeigt sonst den Grund aus dem Protokoll; beim naechsten Oeffnen steht in der Ausgabe, dass sie im Hintergrund laeuft. Erledigte Hintergrund-Aufgaben werden automatisch entfernt. *Nein* = wie bisher in HUMig
- Nicht angeboten (Grund in der Rueckfrage): ohne Profil, fremde Platte, Sonderzeichen im Namen, HUMig auf einer Netzwerkfreigabe, Neustart ausstehend mit Profil-Einstellung "nicht sichern", VM-Export-Ziel als Netzlaufwerk-/subst-Buchstabe. Hinweis bei UNC-Export-Ziel (Computerkonto), Warnung ohne Domaene
- Laeuft dasselbe Profil schon (in HUMig, im Hintergrund, als Zeitplan), wird es nicht ein zweites Mal gestartet - auch nicht von einem Zeitplan oder vom Handy (Pruefung im Zeitplan-Skript: gelb "uebersprungen" mit Teams-Warnung und Ereignis 1001, kein Verlaufseintrag); Hintergrund-Aufgaben sind vom Handy aus nicht startbar
- Profilnamen beim Anlegen/Umbenennen: nur Buchstaben, Ziffern, Leerzeichen und `- _ . ( )`. Zeitplaene mit `"`, `|`, `*`, `?`, `[`, `]` im Profilnamen werden abgelehnt (brachen Aufgaben-Argument bzw. Pruefung der Handy-Fernbedienung)
- **Funktionsaenderung (Sicherheit):** laeuft HUMig von einer Netzwerkfreigabe, lehnt es Zeitplaene und Hintergrund-Laeufe mit hoeheren Rechten (SYSTEM/Administrator) ab - deren Rechte prueft HUMig nicht; bisher ohne Pruefung erlaubt
### Backup-Zeitplan (Profil-Backup)
- **Neu je Zeitplan: "Outlook und Browser vor der Sicherung schliessen"** - Browser bis 20 s, danach beendet; Outlook nur sanft (bis 60 s), **nie beendet** (PST/OST-Schutz) - bleibt es offen, wird trotzdem gesichert und das Modul zum Nachsichern gemeldet. Bei Zeitplan "bei Anmeldung" fragt HUMig nach. Standard aus. Fehlt dabei eine gesperrte PST-Datei, endet das Modul gelb (Warnung) statt gruen. Aus: laufende Programme werden trotzdem gesichert; Meldung, Teams, Protokoll und Bericht nennen die Module, die bald von Hand nachgesichert werden sollten. Umschalten in der Zeitplan-Liste (Rechtsklick auf *Zeitplan ...*)
### Restore
- **Fehlende Programme:** die Abfrage vor dem Restore bietet nur noch Programme der angehakten Module an (Programm-Module des Katalogs, dazu Edge/Chrome/Firefox/Office); weitere fehlende Programme stehen nur als Hinweis in der Ausgabe (Knopf *Fehlende Programme installieren ...*). Bisher wurden alle Programme des Quell-PCs angeboten
- Fehler behoben: Restore auf ein Konto ohne Profil (USMT hat kein Profil angelegt) brach mit "Path ... leere Zeichenfolge" ab, statt nur die Computer-Module zurueckzuspielen
- **Ziel-Konto aus dem Backup:** ist oben ein anderer Benutzer gewaehlt als im Backup (z. B. das angemeldete Admin-Konto), schlaegt *Restore starten* das Konto des Backups vor (vorhandenes Profil am Ziel bzw. `<Ziel-PC>\name` bei lokalen Konten)
- **Fehlendes lokales Konto anlegen:** gibt es das lokale Konto am Ziel-PC nicht, fragt HUMig und legt es mit einem eingegebenen Kennwort an (zweimal, wahlweise Administrator; nicht gespeichert, nicht protokolliert, nie auf einer Befehlszeile) - danach legt USMT das Profil an wie bei Domaenenkonten. USMT `/lac` wird bewusst nicht verwendet (Kennwort im Klartext bzw. leer, laut Microsoft ohne Programm-Einstellungen)
- USMT LoadState Code 14 wird erklaert (lokales Konto fehlt am Ziel-PC)
- Anleitung: Abschnitt *Ziel-Konto hat am PC noch kein Profil* (Domaenen-, lokales und Entra-ID-Konto); Server-Backup *Im Hintergrund sichern*

## v2.1.8 - 2026-10-15
### Server-Backup
- **Neustart ausstehend:** vor jeder Sicherung prueft HUMig, ob Windows auf einen Neustart wartet (Windows Update, Windows-Komponenten, geaenderter Computername) - Windows startet den Server sonst ausserhalb der Nutzungszeit evtl. mitten in der Sicherung neu. Manueller Start: Hinweis in der Rueckfrage; Lauf und Bericht: Hinweis; Zeitplan: Teams-Meldung (Kategorie *Server-Backup mit Warnungen*) und die Sicherung startet trotzdem - oder nicht, wenn im Profil (*Bearbeiten*) "bei ausstehendem Neustart nicht sichern" gewaehlt ist
- **Abgebrochene Laeufe werden gemeldet:** waehrend eines Laufs liegt eine Markierung im Tool-Ordner (je Prozess eine eigene Datei; ob der Lauf noch lebt, entscheidet die Startzeit des Prozesses - Zeitkorrekturen am Server loesen keinen Fehlalarm aus; Oberflaeche und Zeitplan melden denselben Abbruch nur einmal). Endet er ohne Aufraeumen (Neustart durch Windows Update, Absturz, Abmelden), erkennt der naechste Start von HUMig bzw. des Zeitplans den Abbruch: Eintrag *ABGEBROCHEN* mit Ursache aus dem Systemprotokoll (nur wenn der Server seither neu gestartet wurde, z. B. "neu starten am 15.10.2026 01:00 (Windows Update) - ausgeloest von MoUsoCoreWorker.exe"; "Windows Update" nur bei Update-Prozess bzw. Update-Grundcode, nicht bei manuellem Neustart; sonst "HUMig wurde waehrend der Sicherung beendet") im Verlauf (Tool-Ordner und Platte), `Abbruch.txt` im Berichtsordner, Ereignisanzeige und Teams-Meldung (Kategorie *Server-Backup fehlgeschlagen / abgebrochen*). Bisher fehlte so ein Lauf einfach im Verlauf
- Anleitung: Abschnitt *Neustart durch Windows Update* mit den Einstellungen gegen den automatischen Neustart
### Backup / Restore
- Programm-Katalog Visual Studio Code: die Hilfsskripte `askpass` (legt VS Code bei jedem Start neu an, waehrend des Laufs gesperrt) werden nicht mehr gesichert - bisher Fehler, wenn VS Code geoeffnet war
- **Outlook wie die Browser:** laeuft Outlook, fragt HUMig vor dem Backup des Moduls *Office* nach dem Schliessen (geoeffnete PST-Dateien sind gesperrt). Ohne Abfrage (Zeitplan) wird trotzdem kopiert - gesperrte Outlook-Dateien sind dann nur ein Hinweis, kein Fehler. **Funktionsaenderung:** vor dem Restore des Moduls *Office* wird Outlook sanft geschlossen (bis 60 s) - nie hart beendet, weil das offene PST/OST-Dateien beschaedigen kann. Bleibt Outlook offen, werden nur die PST-Dateien ausgelassen (Warnung), Signaturen und Vorlagen kommen trotzdem zurueck. "Ueberspringen" in der Abfrage laesst das Modul aus

## v2.1.7 - 2026-10-15
### Browser (Edge, Chrome, Brave, Vivaldi)
- **Lesezeichen zuverlaessig auf einen neuen PC:** bisher wurde das Profil nur kopiert - auf einem anderen PC verwarf der Browser dabei oft Teile (an PC und Konto gebundene Daten). Das Backup sichert weiter alles; beim Restore entscheidet HUMig nach dem Fall:
  - **gleicher PC und gleiches Konto** (Computer-ID, Computername und Benutzer-SID wie im Backup): alles 1:1 zurueck, auch Kennwoerter, Anmeldungen und PreferenceMACs
  - **anderer PC, Neuinstallation oder anderes Konto:** Lesezeichen werden **zusammengefuehrt** (Ordner *Uebernommen von PC (Datum)* in der Lesezeichenleiste, vorhandene bleiben, kein zweites Mal); ist der Browser am Ziel mit demselben Konto angemeldet, wird nichts eingefuegt (Synchronisierung); Browser am Ziel ohne Profil: Hauptprofil mit Verlauf und Einstellungen. Kennwoerter, Cookies, Zahlungsdaten, Sync-Zustand, `Local State` und PreferenceMACs werden weggelassen und im Bericht als "nicht uebertragbar, so geht's" erklaert
  - Backups aelterer Versionen (ohne Computer-ID) zaehlen immer als anderer PC
- **Konto-Lesezeichen** neuerer Chrome-Versionen (Datei `AccountBookmarks`) werden mit gesichert (auch als HTML) und auf einem anderen PC als Unterordner *Konto-Lesezeichen* mit eingefuegt
- **Kein doppeltes Einfuegen** bei wiederholtem Restore desselben Backups - auch wenn der Browser am Ziel beim ersten Mal noch leer oder ohne Profil war oder der Ordner umbenannt wurde (Kennung im Profil und am Ordner); eigene leere Ordner am Ziel bleiben erhalten
- **Schutz vor Verknuepfungen:** HUMig schreibt als Administrator nie ueber eine Verknuepfung (Junction/Symlink) im Browser-Pfad des Benutzers - geprueft wird jeder Pfadteil und der Zielordner vor dem Kopieren, unmittelbar vor dem Ersetzen noch einmal; eine Lesezeichen-Datei mit zweitem Namen (harter Link) wird weder gelesen noch ueberschrieben; sonst Fehler, nichts geschrieben
- Startet der Browser waehrend des Restores wieder (z. B. Edge-Schnellstart), steht eine Warnung im Bericht
- Gleicher PC wird auch bei Fernzugriff ueber IP-Adresse erkannt (Manifest speichert den echten Computernamen); gleiches Konto: sind beide Konto-IDs bekannt, entscheiden nur diese
- Restore-Bericht zeigt den **erkannten Fall** (*Browser: erkannter Fall*); vorheriger Stand der Lesezeichen am Ziel bleibt als `Bookmarks.humig-vorher` (das ist die Sicherung - nicht `Bookmarks.bak`)
- **Funktionsaenderung:** beim Restore wird der Browser **immer geschlossen** (notfalls beendet, auch ohne Rueckfrage) - auch Firefox; laesst er sich nicht beenden, wird das Modul nicht geschrieben. *Neuere Dateien am Ziel nicht ueberschreiben* gilt fuer diese Browser nicht
- Backup legt je Profil die Lesezeichen zusaetzlich als **HTML** (in jeden Browser importierbar) und eine **Liste der Erweiterungen** mit Store-Links in den Ordner `Browser-Lesezeichen` des Backups
- Manifest enthaelt zusaetzlich die Computer-ID (MachineGuid), den echten Computernamen und die Browser-Versionen
- Bei neuem Browser-Profil am Ziel werden installierte Erweiterungen nicht mehr mitkopiert (ohne die an den PC gebundenen Einstellungen waeren sie verwaist) - Liste mit Links im Backup

## v2.1.6 - 2026-10-14
### Backup
- **Archiv aufheben auf NAS/Freigaben behoben:** die Markierung `HUMig-Archiv.txt` wurde schreibgeschuetzt angelegt - manche NAS bilden das als Dateirechte ab und lassen es danach von Windows aus (auch als Administrator) nicht mehr entfernen. Neue Markierungen ohne Schreibschutz; *Archiv aufheben* versucht bei alten den Schreibschutz zu entfernen und loescht die Datei. Geht das nicht, nennt HUMig die Datei, die am Server bzw. NAS geloescht werden muss

## v2.1.5 - 2026-10-14
### Backup
- **Backup als Archiv einfrieren** (Reiter *Restore* > *Als Archiv*, mit Rueckfrage): kein fortlaufendes Backup - auch kein Zeitplan - schreibt mehr hinein; ist es das neueste dieses PCs/Benutzers, legt der naechste Lauf ein neues Backup an. Die Aufbewahrung zaehlt Archive nicht mit und schlaegt sie nie vor (auch nicht im Zeitplan), *Loeschen* und *Geloeschte leeren* lehnen ab, beiseitegelegte Dateien (`_GELOESCHT`) bleiben dauerhaft. Spalte *Archiv* in der Backup-Liste, Hinweis in der Uebersicht `Backups.html`. Markierung = schreibgeschuetzte Datei `HUMig-Archiv.txt` im Backup-Ordner (keine Aenderung von Rechten, geht auf USB, NAS, Freigabe); *Archiv aufheben* macht es wieder normal. Typischer Fall: erstes Backup mit fast allem "zur Sicherheit", danach engere Auswahl
### Handy-Fernbedienung und Status
- **App-Updates-Fehler verschwinden, sobald sie erledigt sind:** dieselbe App wurde am selben PC danach erfolgreich aktualisiert oder eine spaetere Suche findet fuer sie kein Update mehr (bisher blieben Fehler 7 Tage stehen) - am Handy und im Reiter *Status*
- Am Handy erscheinen auch die Laeufe des App-Updates-Zeitplans dieses PCs im 7-Tage-Ergebnis (bisher erst nach *Verlauf uebernehmen*)

## v2.1.4 - 2026-10-14
### Installation
- **Erstinstallation in einer Zeile** (PowerShell als Administrator): `irm https://github.com/ChiliApple/HUMig/releases/latest/download/Install.ps1 | iex` - fragt nach dem Zielordner (Vorschlag `C:\Program Files\HUMig`), laedt `Pull.ps1` aus dem freigegebenen Release, prueft dessen Pruefsumme und installiert. `Install.ps1` und `Pull.ps1` haengen dafuer an jedem Release
- `Pull.ps1` **allein in einem leeren Ordner** installiert jetzt genau dort (bisher immer nach `Desktop\HUMig`); in einer HUMig-Installation weiter Update an Ort und Stelle, aus einem Ordner mit anderen Dateien (z. B. *Downloads*) weiter nach `Desktop\HUMig`; nie in Laufwerkswurzel, Windows-, Programm-, Temp-, Benutzer-, Desktop- oder Downloads-Ordner selbst
### Doku
- Neue Seite **Einstieg** (`Docs/Einstieg.html`): typische Situationen Schritt fuer Schritt statt Funktionsliste - neuer PC, vor einer Neuinstallation, Datei weg, Server-Backup, Programme aktuell halten, Softwareverteilung, Problem-PC, Handy; warum zusaetzlich zur Cloud sichern
- README: Installation in einer Zeile und Einstieg ganz oben; INSTALL und Anleitung mit beiden Installationswegen und dem richtigen Zielordner (bisher stand dort "in den Zielordner legen" - das galt nur fuer Updates)
- Bild der Handy-Startseite mit neutralen Beispielnamen

## v2.1.3 - 2026-10-14
### Handy-Fernbedienung
- **Zeitplaene vom Handy sofort starten** (Reiter *Vorgang* > *Zeitplan jetzt starten*): Profil-Backups (eigene, ohne Adminrechte angelegt), Server-Backups und App-Updates dieses PCs. **Standard aus**, je Art einzeln einschaltbar unter Einstellungen > Handy; Server-Backup und App-Updates nur als Administrator
- Schutz: Handy sieht nur eine zufaellige Kennung; vor jedem Start prueft HUMig die Aufgabe erneut (Ordner, Konto, genau ein Befehl mit HUMigs eigenem Skript) - eine veraenderte oder gleichnamige fremde Aufgabe wird nicht gestartet; SYSTEM-Aufgaben nur, wenn normale Benutzer den Programmordner und die uebergeordneten Ordner nicht aendern koennen; Einmal-Bestaetigung (30 s, je Handy, hoechstens 3 offen); nicht wenn schon laufend; Server-Backup nicht, solange eine Server-Sicherung, ein anderer HUMig-Zeitplan oder in HUMig ein Vorgang laeuft; hoechstens 1 Start je Aufgabe und Minute, 5 in 10 Minuten; Zugriffsprotokoll mit Geraet und Aufgabe; Push-Meldung am Ende des Laufs
- Liste und Pruefung der Zeitplaene im Hintergrund (Oberflaeche wartet nicht auf die Aufgabenplanung)
### Sicherheit
- **Ordnerrechte: auch die Ordner ueber dem HUMig-Ordner** werden geprueft (beim Start als Administrator, in `Pull.ps1` als Hinweis). Duerfen normale Benutzer einen davon umbenennen oder ersetzen - z. B. `C:\Tools` mit den Standardrechten von `C:\` -, koennten sie den abgesicherten HUMig-Ordner wegbenennen und einen eigenen hinlegen, den geplante Aufgaben (Server-Backup als SYSTEM) und der naechste Start als Administrator ausfuehren wuerden. HUMig fragt und sichert auf Wunsch **nur den Ordner selbst** ab (Besitzer Administratoren; kein Umbenennen/Loeschen/Rechte aendern fuer Nicht-Administratoren; Lesen/Anlegen und die Rechte der Unterordner anderer Programme bleiben). Geschrieben wird nur die Rechteliste dieses einen Ordners (kein Durchlauf durch den Unterbaum, auch bei grossen Ordnern sofort); er erbt danach nichts mehr von oben. Laufwerkswurzeln (z. B. `D:\` mit Standardrechten) werden nicht faelschlich gemeldet; eine Verknuepfung (Junction) im Pfad wird gemeldet und nie geaendert. Ordner unter `C:\Users` werden nie geaendert, nur gemeldet. **Funktionsaenderung:** bestehende Installationen z. B. unter `C:\Tools` bekommen beim naechsten Start diese Rueckfrage
- Ordnerrechte-Pruefung erkennt Administrator-Konten auch auf Domaenencontrollern und bei verwaisten Eintraegen in der Gruppe Administratoren (bisher dort Fehlalarm)
- Dieselbe Pruefung beim Anlegen eines Server-Backup-Zeitplans und eines Profil-Backup-Zeitplans mit Administratorrechten (absichern und planen / trotzdem planen / nicht planen)
- Empfehlung fuer Server und gemeinsam genutzte PCs jetzt `C:\Program Files\HUMig` (Anleitung, INSTALL, Hinweise beim Planen)
### Installation/Update
- `Pull.ps1`: **GitHub-Abfragegrenze erkannt** (ohne Anmeldung 60 Abfragen je Stunde und Internet-Adresse, im Schulnetz schnell erreicht) - nennt die Uhrzeit, ab der es wieder geht, statt faelschlich nach einem Token fuer ein "privates Repo" zu fragen
- Tests: Beispiel-Adressen ohne echte Adressen
### Berichte
- Backup-, Restore- und Server-Backup-Bericht am Handy gut lesbar (einheitliche Schriftgroesse, lange Pfade umbrochen); am PC unveraendert

## v2.1.2 - 2026-10-14
### Handy-Fernbedienung
- **Push-Meldung in Kurzform** mit Menge und Dauer, z. B. "Backup - erfolgreich · 8,01 GB · 5 min 12 s"; mehrere Meldungen kurz hintereinander erscheinen gemeinsam (bis 3 Zeilen)
- *Bericht*: oeffnet sich zuverlaessig im eigenen Fenster; in der iPhone-App (Home-Bildschirm) erscheint ein Link *Bericht oeffnen* zum Antippen
- Berichte auf einer Freigabe/einem Netzlaufwerk werden bei laufender Fernbedienung im Hintergrund nach `%LOCALAPPDATA%\HUMig\remote-reports` kopiert (hoechstens 10, aufgeraeumt mit dem Verlauf) - eine spaeter getrennte Freigabe haelt die Handy-Seite nicht mehr an; ohne Fernbedienung bzw. aus aelteren Verlaeufen bleibt so ein Bericht am Handy ohne Knopf
- Datentraeger fuer die Server-Backup-Kachel werden im Hintergrund gelesen (schlafende Platte friert die Oberflaeche nicht mehr ein); scheitert die Abfrage, bleiben die zuletzt bekannten Platten stehen
- Alter der Push-Meldung rechnet der PC (Handy-Uhr darf abweichen); ein defekter Eintrag in `remote-history.json` leert nicht mehr den ganzen Verlauf; Ausschalten der Fernbedienung wartet nicht mehr auf einen haengenden Versand
### Sicherheit
- Lokale Berichtskopien: kein Kopieren/Loeschen, wenn der Ordner eine Verknuepfung (Junction/Symlink) ist; geloescht werden nur eigene Dateinamen
- App-Updates: Paket-ID und Quellname duerfen keinen Zeilenumbruch am Ende haben (Pruefung mit `\z`)
### Doku und Tests
- Anleitung und README: Bilder der Handy-Seite (Status, Vorgang, Letzte Vorgaenge, Push, Koppeln) mit Beispieldaten
- Logo-Dateien ohne eingebettete Herkunfts-Metadaten (Bild unveraendert)
- Test der Listen-Rueckgaben prueft jetzt alle Skripte ueber den Syntaxbaum; neue Tests fuer Verlauf, Meldungsalter, Netzpfade, Hintergrund-Arbeiten und Kurzform

## v2.1.1 - 2026-10-13
### Handy-Fernbedienung
- Reiter *Vorgang*: **geschaetzte Restzeit** ("noch ca. 3 min") und beim Backup die **Menge** ("1,18 GB von 2,47 GB")
- **Letzte Vorgaenge:** die letzten 10 laengeren Vorgaenge mit Ergebnis, Dauer und Menge; *Bericht* oeffnet den Bericht am Handy (Einmal-Adresse fuer 60 s, strenge Richtlinie ohne Skripte)
- Startseite: **Server-Backup-Kachel** je Profil (angesteckte Platte mit freiem Platz, naechste Platte laut Rotation, Archiv faellig, Zustand der Platten) und **App-Updates je PC** (letzte Suche, Zeitplan, letzte 7 Tage mit fehlgeschlagenen Programmen und Grund)
- **Push bei Fehlern im App-Updates-Zeitplan** dieses PCs (solange HUMig offen ist); der Text der Meldung kommt weiterhin direkt vom PC
- Fenster *Handy*: das Feld *Adresse fuer den QR-Code* war bei zweizeiligem Text abgeschnitten
### Doku
- Funktionsseite: Handy-Fernbedienung in den Top 10 und als eigene Gruppe; Anleitung: was das Handy zeigt, Hinweis "pro PC nur eine HUMig-Kopie mit Fernbedienung"

## v2.1.0 - 2026-10-13
### Stabile Version (Kanal Stabil) - Zusammenfassung seit v2.0.127
Gleicher Programmstand wie v2.0.141 (gepruefter Stand). Die Einzelheiten stehen in den Abschnitten v2.0.128 bis v2.0.141.
- **Neu: Handy-Fernbedienung** (App auf dem Startbildschirm, HTTPS mit eigener CA je PC, QR-Kopplung): Startseite, laufender Vorgang mit Live-Anzeige (Durchsatz, CPU, RAM), Konsole, Abbrechen, **Push-Meldung bei Vorgangsende** (ohne Inhalt)
- **App-Updates:** WinGet-Modul immer im eigenen Prozess (kein Absturz von HUMig mehr, z. B. Server 2019), Windows Server 2022 unterstuetzt, Suche als SYSTEM als Ersatzweg, *Mehrfachaktion App-Updates suchen*, strengere Pruefung von Paket-ID und Quelle
- **Server-Backup:** Teams-Meldung auch fuer in HUMig gestartete Laeufe (auch bei Abbruch), Fehler beim Ereignistext behoben (Abbruch nach erfolgreicher Sicherung, Platte nicht ausgeworfen), VM-Export loescht aeltere Exporte nie mehr vor dem neuen
- **Backup:** Fortschritt nach Datenmenge (laeuft auch bei grossen Ordnern mit)
- **Softwareverteilung/Testinstallation:** /ALLUSERS bei Inno Setup, bessere Vorschlaege, Erkennung von Installationen ins Benutzerprofil
- **Update-Check:** GitHub-Abfragegrenze wird klar gemeldet, Ergebnis 30 Minuten zwischengespeichert
- **HUPilot:** Start als Administrator nur nach Bestaetigung mit Pfad und Warnung bei USB-Stick, Freigabe oder beschreibbarem Ordner

## v2.0.141 - 2026-10-13
### Behoben (Pruefung v2.0.140)
- **Profil-Backup brach mit Platzpruefung ab, wenn ein Eintrag (z. B. Dokumente) mehr als 2 GB zu kopieren hatte** (neu in 2.0.140, Fortschritt nach Datenmenge) - Zahl lief ueber den Bereich einer 32-Bit-Zahl. Neuer Test mit 3 GB / 900 GB
- Push-Meldungen erreichten ab zwei Handys keines, ohne Handy kam nach jedem Vorgang eine Fehlwarnung; die HUPilot-Warnung zeigte "System.Object[]" statt der Gruende. Ein neuer Test prueft jetzt alle Funktionen, die Listen als ein Objekt zurueckgeben, im ganzen Code
- Push: Ablehnung der Anmeldung (401/403, z. B. falsche PC-Uhr) traegt ein Handy erst nach 3 Ablehnungen in Folge aus und weist auf die Uhrzeit hin; Anmeldung je Push-Dienst hoechstens stuendlich neu (Apple); Zeitlimit nach Anzahl der Handys, nicht zugestellte werden gemeldet, Aufraeumen ohne die Oberflaeche zu blockieren; am Handy wartet das Zeitlimit auch das Lesen der Antwort ab
- Fortschritt: auch *Zusaetzliche Ordner* laufen waehrend des Kopierens mit
- HUPilot-Warnung: Konten, die selbst Administrator sind, gelten nicht mehr als Risiko (wie bei der Pruefung des Programmordners); zusaetzlich geprueft: hoehere Ordner, die andere Konten ersetzen duerfen
- App-Updates: Namen eigener WinGet-Quellen duerfen wieder Leerzeichen enthalten (z. B. "Firma Intern") - weiterhin keine Anfuehrungszeichen, kein \ und kein - am Anfang

## v2.0.140 - 2026-10-13
### Neu
- **Push-Meldungen aufs Handy** (Handy-Fernbedienung, *Mehr* > *Benachrichtigungen*): Meldung, wenn ein laengerer Vorgang am PC endet - auch bei geschlossener App. Ohne Inhalt ueber den Push-Dienst des Browsers (Google/Apple/Mozilla/Microsoft); den Text holt das Handy im selben Netz direkt vom PC. Eigener VAPID-Schluessel je Konto (DPAPI), nur Adressen der Push-Dienste werden angenommen
- **Teams-Meldung auch fuer in HUMig gestartete Server-Backups** (bisher nur Zeitplan) - mit denselben Zielen und Kategorien, auch bei einem Abbruch durch einen Fehler (nicht bei *Abbrechen*)
### Verbessert
- Fortschritt beim Backup nach **Datenmenge** statt nach Anzahl der Eintraege - grosse Teile wie das Chrome-Profil laufen nicht mehr lange bei 0 %, der Ring am Handy und der Balken am PC bewegen sich waehrend des Kopierens
- Verlaufslinien (Kopieren, CPU, Arbeitsspeicher) am PC und am Handy beginnen rechts und wandern nach links (wie im Task-Manager)
### Sicherheit (Pruefung v2.0.137)
- VM-Export nach der Sicherung (auch Zeitplan) loescht aeltere Exporte **nie mehr vorher** - reicht der Platz nicht fuer alten und neuen Export, wird die VM ausgelassen und gemeldet, der vorhandene Export bleibt
- Handy koppeln: der Code gilt nur **fuer ein Handy** - danach zeigt das Fenster sofort einen neuen
- HUPilot: vor dem Start als Administrator zeigt HUMig die genaue Datei und warnt bei USB-Stick, Freigabe oder einem Ordner, den normale Benutzer aendern duerfen

## v2.0.139 - 2026-10-13
### Handy-Fernbedienung
- Reiter **Vorgang**: Live-Anzeige wie am PC - Kopieren (Lesen/Schreiben in MB/s, Durchschnitt, Spitze), CPU und Arbeitsspeicher, jeweils mit Verlauf der letzten 60 Sekunden. Nach dem Ende bleibt der Durchschnitt stehen

## v2.0.138 - 2026-10-13
### Behoben (Pruefung v2.0.137)
- **Server-Backup endete seit v2.0.123 immer als Abbruch** (Fehler beim Formatieren der Ereignismeldung) - geplante Sicherungen meldeten "Abbruch"/FEHLGESCHLAGEN, obwohl die Sicherung gelungen war, und die Platte wurde danach **nicht ausgeworfen bzw. offline geschaltet**. Ein neuer automatischer Test prueft alle Formatierungen im Code
- App-Updates: Paket-ID und Quelle aus der gelesenen Liste werden vor dem Aufruf von winget.exe als SYSTEM streng geprueft (keine Leerzeichen/Anfuehrungszeichen) - ein Benutzer kann so keine zusaetzlichen winget-Parameter einschleusen. Neue Quellen nur mit einfachem Namen
- App-Updates: eine Ausnahme mit ungueltigem Platzhalter (z. B. `Tool [Beta`) bricht den Lauf nicht mehr ab
- *WinGet einrichten* am Ziel-PC: Ausgaben des Unterprozesses auf stderr zaehlen nicht mehr als Fehler (entscheidend ist der Exitcode)
- Handy-Fernbedienung: **SHA-256-Fingerabdruck** der CA im Fenster *Handy* (und Hinweis auf der Seite) zum Vergleichen am Handy; Firewall-Regel nur fuer http.sys (Programm *System*); Port-Freigabe fuer den Benutzer-Modus gilt auch fuer Administratoren, eine fremde Reservierung wird nie geloescht; eine zweite HUMig-Instanz (z. B. andere RDP-Sitzung) raeumt die laufende Fernbedienung nicht mehr als "Rest" weg; gebundene Zertifikate werden nicht geloescht; Zugriffsprotokoll wird nicht in eine Verknuepfung geschrieben
- Testinstallation: `C:\Users\Public` gilt nicht mehr als Benutzerprofil
- Update-Check: die Sperre wegen der GitHub-Abfragegrenze dauert hoechstens gut eine Stunde (auch bei falsch gehender PC-Uhr)

## v2.0.137 - 2026-10-13
### Update
- **GitHub-Abfragegrenze** (ohne Anmeldung 60 Abfragen je Stunde fuer alle Geraete hinter derselben Internet-Adresse): HUMig meldet jetzt klar, ab wann es wieder geht (statt "privat?"), und fragt bis dahin nicht mehr. Ein erfolgreicher Update-Check gilt 30 Minuten; nach Einstellungen, Token oder Signieren wird sofort neu gefragt. Abhilfe: Nur-Lese-Token (Rechtsklick auf *Update* > *GitHub-Token*)
- *Andere Version / Vorversion*: dieselbe klare Meldung bei der Abfragegrenze

## v2.0.136 - 2026-10-13
### Neu: Handy-Fernbedienung
- Status und laufende Vorgaenge am Handy ansehen und abbrechen - im selben Netz, als App auf dem Startbildschirm (PWA). Knopf **Handy** unten rechts: Ein/Aus, QR-Code und 6-stelliger Kopplungscode, gekoppelte Handys
- Handy-Seite: Startseite (Hinweise, Zeitplaene, letzte Sicherungen, Server-Backup, App-Updates), laufender Vorgang mit Fortschritt und Konsole live, *Abbrechen* mit Bestaetigung am Handy
- Sicherheit: HTTPS mit eigener CA je PC (nur fuer diesen PC und private IP-Bereiche, Schluessel nicht exportierbar), Geraete-Token mit 256 Bit (gespeichert nur der Hash), Sperre nach Fehlversuchen, Firewall-Regel nur in Domaenen-/privaten Netzen und nur solange aktiv, strenge Sicherheitsrichtlinie der Webseite, Zugriffsprotokoll `Logs\Remote`
- Einstellungen > **Handy**: automatisch einschalten, Port (Pruefung auf belegte Ports), Laufzeit, weitere erlaubte Netze, einmalige Einrichtung fuer den Benutzer-Modus durch einen Administrator

## v2.0.135 - 2026-10-13
### Werkzeuge
- *Geraete (AD) / Mehrfach*: neue Aktion **App-Updates suchen** - uebernimmt die angehakten PCs als Ziel in den Reiter App-Updates und sucht dort (danach wie gewohnt aktualisieren oder Zeitplan anlegen)

## v2.0.134 - 2026-10-13
### Behoben
- App-Updates suchen: brach das Lesen im Konto des angemeldeten Benutzers ohne Ergebnis ab (z. B. Windows lehnt den Start der Aufgabe ab, 0x800710E0), meldete HUMig "0 Updates". Jetzt liest HUMig dann als SYSTEM (PowerShell 7, nur Programme fuer alle Benutzer); gibt es gar kein Ergebnis, steht der PC als *nicht gelesen* da. Der Rueckgabewert der Aufgabe steht zusaetzlich als Hex-Code im Hinweis

## v2.0.133 - 2026-10-13
### Behoben
- *WinGet einrichten*: war das Modul Microsoft.WinGet.Client schon fuer alle Benutzer installiert, brach die Einrichtung mit "not catalog signed" ab (erneutes Installieren derselben Version). Jetzt wird nur aktualisiert, wenn es eine neuere Version gibt; klappt das nicht, geht es mit dem vorhandenen Modul weiter (WinGet reparieren)
- *WinGet einrichten*: fehlt der App Installer ganz (z. B. Windows Server 2022), steht das als Info statt als Warnung da - er wird danach von GitHub geladen
- Testinstallation: entspricht der Vorschlag schon den Paket-Einstellungen, steht das jetzt in der Konsole (bisher kam einfach keine Frage)

## v2.0.132 - 2026-10-13
### Behoben
- Testinstallation: falscher Hinweis *Setup installiert nur ins Benutzerprofil* bei Programmen fuer alle Benutzer (z. B. Greenshot mit `/ALLUSERS`). Der gemeinsame Ordner `AppData\Local\Programs\Common` zaehlt nicht mehr; neue Ordner im Profil zaehlen nur, wenn das Setup keinen Eintrag in *Apps & Features* anlegt - sonst entscheidet der Eintrag

## v2.0.131 - 2026-10-13
### Behoben
- App-Updates: stuerzt das WinGet-Modul ab, bietet HUMig *WinGet einrichten* wieder an (ausser auf Windows Server 2019) - auf Windows Server 2022 ist meist der App Installer nicht vollstaendig eingerichtet, das behebt die Einrichtung (`Repair-WinGetPackageManager -AllUsers`). Der Hinweis nennt das jetzt

## v2.0.130 - 2026-10-13
### Behoben
- **Softwareverteilung, Testinstallation:** Inno-Setups (z. B. Greenshot) wurden ohne `/ALLUSERS` getestet und landeten im Benutzerprofil - die Erkennung fand das Programm danach nicht. HUMig ergaenzt `/ALLUSERS` jetzt vor dem Test, ausser `/ALLUSERS` oder `/CURRENTUSER` ist schon eingetragen. Danach den Vorschlag fuer die Erkennung uebernehmen
- Ein Deinstallationsbefehl, der ins Sandbox-Benutzerprofil zeigt (frueherer Test), wird vor dem Test geleert und neu ermittelt

## v2.0.129 - 2026-10-13
### Behoben
- **App-Updates: HUMig stuerzte auf Windows Server 2019 ab** ("Windows PowerShell funktioniert nicht mehr" bei *WinGet wird geprueft*). Das WinGet-Modul laeuft jetzt immer in einem eigenen Prozess (Pruefen, *WinGet einrichten*, Einrichtung am Ziel-PC): stuerzt es ab, bleibt HUMig offen und meldet *WinGet-Modul ist abgestuerzt* mit Fehlercode; *WinGet einrichten* wird dann nicht mehr angeboten
- Softwareverteilung: auf Windows Server 2019 sucht HUMig Pakete nur noch ueber winget.exe (eigener Prozess), nicht ueber das WinGet-Modul

## v2.0.128 - 2026-10-12
### App-Updates
- **Windows Server 2019 experimentell:** HUMig richtet WinGet dort wie auf Server 2022 ein (`Repair-WinGetPackageManager -AllUsers`) - von Microsoft nicht unterstuetzt, Hinweis in der Konsole; klappt es nicht, wird der PC als *nicht gelesen* gemeldet

## v2.0.127 - 2026-10-12
### App-Updates
- **Windows Server 2022:** WinGet wird jetzt unterstuetzt - fehlt es am Ziel-PC, richtet HUMig es beim Suchen fuer alle Benutzer ein (`Repair-WinGetPackageManager -AllUsers`, von Microsoft nur eingeschraenkt unterstuetzt); *WinGet einrichten* an diesem PC ebenso
- Ist WinGet am Ziel-PC nicht nutzbar (keine Quelle lesbar, z. B. "Klasse nicht registriert"), meldet HUMig den PC als *nicht gelesen* mit Hinweis - bisher "0 Updates"
- Updates fuer alle Benutzer (als SYSTEM) und Zeitplan: winget.exe findet jetzt die Visual-C++-Laufzeit des App-Pakets (bisher Fehler 0xC0000135 z. B. auf Windows Server 2022); der Fehlercode wird mit Abhilfe erklaert
- Programme mit Dienst (z. B. Windows Admin Center): Unterprozesse des Dienstes gelten nicht mehr als Fenster; nach dem Stoppen wartet HUMig bis zu 20 s, bis Dienst und Unterprozesse beendet sind (bisher wurde das Update teils uebersprungen - "Programm liess sich nicht schliessen")

## v2.0.126 - 2026-10-12
### Werkzeuge
- Neuer Knopf *HUPilot ...* (Werkzeuge, Computer): oeffnet HUPilot-Setup an diesem PC (eigenes Werkzeug fuer Windows Autopilot per USB-Stick); beim ersten Mal HUPilot-Setup.cmd waehlen oder Anleitung oeffnen, Rechtsklick waehlt den Ordner neu (`Config\hupilot.json`)
- *Autopilot-Hash* (einzeln und *Geraete (AD) / Mehrfach*): ist HUPilot eingetragen, koennen die Hashes direkt an HUPilot uebergeben werden (`HUPilot\logs\hashes.csv`, hochladen mit *Hashes importieren*)
- System (dieser PC): alle Direktaufrufe (Taskmanager, Dienste, Registry, Verwaltungskonsolen, Systemsteuerung ...) starten wieder immer mit Administratorrechten - auch wenn HUMig ohne Adminrechte laeuft (Windows fragt dann nach). Ausnahme: *Autostart-Apps* (Einstellungen-App)

## v2.0.125 - 2026-10-12
### Behoben
- *Zeit synchronisieren*: nach dem Start des Windows-Zeitdienstes wartet HUMig jetzt, bis er bereit ist, und laedt die Zeit-Einstellungen neu (bisher "nicht synchronisiert, da der Zeitdienst inaktiv war"). "Nicht synchronisiert" wird als FEHLER gemeldet, auch wenn w32tm Exitcode 0 liefert; dann Neustart des Dienstes und zweiter Versuch, sonst Anzeige von Zeitquelle, Einstellungen und moeglichen Ursachen

## v2.0.124 - 2026-10-12
### Behoben
- Werkzeug *Domaene / Zeit / Kerberos* › *Zeit synchronisieren*: Fehler 0x80070426 ("Dienst wurde nicht gestartet") - der Windows-Zeitdienst (W32Time) wird jetzt vorher gestartet; ein deaktivierter Dienst wird gemeldet, danach ein zweiter Versuch und Anzeige der Zeitquelle
- Server-Backup › *VMs exportieren ...*: Fenster laesst sich vergroessern, die VM-Liste waechst mit

## v2.0.123 - 2026-10-12
### Server-Backup: VM-Export
- Neuer Knopf *VMs exportieren ...*: ausgewaehlte VMs mit Hyper-V exportieren (vollstaendige Kopie je VM, an jedem Hyper-V-Host mit *Virtuellen Computer importieren* wiederherstellbar) - auf die Platte (Ordner `HUMig-Export`) oder in einen beliebigen Ordner bzw. eine Freigabe
- Im Profil: *Nach jeder Sicherung automatisch exportieren* - laeuft nach jedem Server-Backup des Profils, auch im Zeitplan; Ergebnis in Bericht, Verlauf, Ereignis und Teams-Karte. Ein Export-Fehler macht die Sicherung zur Warnung, die Sicherung selbst bleibt unberuehrt
- Laufende VMs anwendungskonsistent (Produktionspruefpunkt), sonst absturzkonsistent mit Warnung; Platzpruefung vorab, Pruefung auf Konfiguration und alle virtuellen Festplatten, einstellbare Anzahl Exporte je VM (aeltere werden erst nach einem erfolgreichen neuen Export geloescht), `Export-Info.txt` mit Anleitung zum Importieren
- Export per Knopf: Ereignisse 1010/1011/1012, Protokoll `Logs\ServerBackup\Export_*.log`
### Teams-Benachrichtigung
- Je Ziel waehlbar, fuer welche Server-Backup-Profile es Meldungen bekommt (alle oder Auswahl) - z. B. je Standort ein eigener Kanal bei mehreren Profilen am selben Hyper-V-Host. Umbenannte Profile werden mitgenommen
- Neue Kategorie *VM-Export fehlgeschlagen / mit Warnungen* (Standard an)
### Dokumentation
- Anleitung: neue Abschnitte *VM-Export* und *HUMig-Sicherung oder VM-Export?* (Gegenueberstellung, Empfehlung), Wiederherstellen aus einem Export, Teams-Ziele je Profil

## v2.0.122 - 2026-10-11
### Softwareverteilung: Testinstallation in der Windows Sandbox
- Neuer Knopf *Testinstallation in der Sandbox*: installiert das Paket in der Windows Sandbox mit genau demselben Code wie bei der Verteilung, optional mit Deinstallationstest - Ergebnis OK / mit Hinweisen / fehlgeschlagen mit Exitcode, Dauer, sichtbaren Fenstern, Desktop-Verknuepfungen, Installation ins Benutzerprofil, neuen Eintraegen und Protokollen
- Vorschlag fuer Erkennung und stille Deinstallation zum Uebernehmen; Testergebnis wird beim Paket gespeichert (gilt fuer alle Admins), Kennzeichen in der Liste (getestet / Hinweise / fehlgeschlagen / ungetestet / veraltet), Hinweis in der Bestaetigung vor dem Verteilen
- Sandbox fehlt: HUMig bietet das Aktivieren an (Windows Pro/Education/Enterprise); Fenstergroesse und -lage der Sandbox werden gemerkt; grosse Pakete und Pakete auf Freigaben werden im Hintergrund lokal gespiegelt
### Softwareverteilung: weitere Funktionen
- Neue Paketfelder: Deinstallation, Erkennung per Registry-Schluessel oder Datei/Ordner, *Keine Desktop-Verknuepfung*, Abhaengigkeiten, WinGet-ID
- Abhaengigkeiten werden beim Verteilen vorher installiert (vorhandene uebersprungen, Kreislaeufe abgelehnt)
- *Deinstallieren ...* (gewaehlter PC oder mehrere PCs), *Status auf PCs ...* (installiert/Version je PC, letztes Ergebnis in `Softwareverteilung\_status`)
- *Neue Version (WinGet) ...* laedt den neuesten Installer ins Paket und passt Silent-Schalter und Erkennung an
- Setup-Dateien und Ordner koennen auf die Paketliste gezogen werden (nur aus einem Explorer mit Administratorrechten)
- Selbsttest (Test-HUMig.ps1) prueft das Sandbox-Skript und ob die Windows Sandbox aktiviert ist
### Dokumentation
- Neue Seite **Funktionen im Ueberblick** (`Docs/Funktionen.html`, auch als Webseite ueber GitHub Pages): die zehn wichtigsten Funktionen und alle Funktionen nach Bereichen, verlinkt im README

## v2.0.121 - 2026-10-11
### Sicherheit
- **Ordnerrechte beim Start:** die Pruefung (HUMig-Ordner, Config, Functions, XAML, BIN, Tools) laeuft jetzt **bevor** HUMig etwas aus dem Ordner laedt - gleiche Rueckfrage wie bisher (Absichern / Trotzdem / Nie mehr fragen). *Nie mehr fragen* gilt nur, wenn `settings.json` einem Administrator gehoert und fuer Benutzer nicht beschreibbar ist. Absichern setzt zusaetzlich den Besitzer Administratoren
- **Backup-Ordner im HUMig-Ordner:** jeder Benutzer sieht nur die Ordnernamen und oeffnet nur eigene Backups (bisher konnten alle Benutzer alle Backups lesen); ein Admin-Backup eines Benutzers bleibt fuer diesen lesbar. `Pull.ps1` stellt das bei Installation/Update als Administrator ein
- **Restore als Administrator:** Registry-Dateien aus dem Backup werden nur in den Zweig des Zielbenutzers bzw. den Schluessel des Moduls importiert; *Zusaetzliche Ordner* mit Ziel unter Windows, Programme, ProgramData oder im HUMig-Ordner kommen ins Profil (`Zusaetzliche Ordner`); Aufgaben, Schriftarten, Treiber, Drucker und Freigaben aus einem Backup, das nicht von einem Administrator stammt, nur nach Rueckfrage. Aufgaben-Import, *An Originalort zurueck* und Freigaben aus Backup kennzeichnen Systemziele und erhoehte Rechte mit ACHTUNG
- Besitzer-Setzen nach dem Restore und *Profil zuweisen* folgen keinen Verknuepfungen nach ausserhalb des Profils mehr (*Profil zuweisen* bricht dann mit Liste ab)
- *Speicher aufraeumen* folgt keinen Verknuepfungen (Junction) in Temp-Ordnern der Benutzer
- `%ProgramData%\HUMig`: ein von einem Benutzer vorab angelegter Ordner bzw. Inhalt wird beiseitegelegt und neu angelegt statt uebernommen
- Berichte/Links bei HUMig unter fremdem Admin-Konto: Programm nur noch aus der Registrierung des PCs (Browser bzw. registrierte Zuordnung), keine Skript-/Installer-Programme
- Cloud-Ordner-Sicherung folgt keinen Verknuepfungen (Junction/Symlink)
- Update: signierte Pruefsummen-Datei enthaelt die Version (`# HUMig-Release <tag>`) und wird beim Update und beim Signieren gegen das Release geprueft (Pflicht ab 2.0.121)
- Automatische Tests: Schreibrecht nur im Release-Schritt
### Behoben
- Geplantes Profil-Backup: nach einer Massenloeschung loescht die Aufbewahrung 14 Tage lang keine alten Backups; USB-Laufwerk wird auch nach Abbruch, Platzmangel oder ohne sicherbare Module ausgeworfen
- Startseite: mehrere Backup-Zeitplaene wurden zu einer Zeile zusammengefasst
- Aufbewahrung/Uebersicht brach ab, wenn ein Backup-Ordner waehrend der Auswertung verschwand
- Anmeldeskript nach Restore: Profilordner mit Apostroph (z. B. O'Brien) zerstoerte das Skript
- Browser-Sperre: nur gesperrte/verschwundene Dateien sind ein Hinweis, andere Kopierfehler (Zugriff verweigert, Ziel voll) wieder ein Fehler
- Teams: Massenloeschung aus geplanten Profil-Backups wird auch gemeldet, wenn nur diese Kategorie an ist; fehlgeschlagene Meldungen werden je Ziel bis zu 3-mal wiederholt; je Benutzer hoechstens 10 Meldungen pro Stunde (darueber Sammelkarte); Einstellungen: nach *Entfernen* ging eine eingetippte Adresse an das naechste Ziel; Server-Backup: reine Hinweise (VM offline gesichert) zaehlen nicht als Warnung
- App-Updates: Ausnahmen werden am Ziel-PC vor dem Aktualisieren erneut geprueft; Hinweis, dass bestehende Zeitplaene alte Ausnahmen behalten
- Profil erneuern/zuweisen: bricht ab, wenn die Registry-Sicherung fehlschlaegt; Profil erneuern baut bei Fehler zurueck
- Software-/Treiberverteilung: hinterlegte Anmeldedaten fuer den PC werden genutzt, wenn die Verbindung ohne scheitert; Windows-Installer-Sperre wird nach der Pruefung freigegeben
- Beschaedigte `settings.json`/`modules.json` werden nicht mehr stillschweigend ueberschrieben (Einstellungen: Rueckfrage mit Sicherung); Einstellungen werden ueber eine Zwischendatei geschrieben
- Rueckmeldung: bei vielen Programmen war die GitHub-Adresse zu lang (Fehlerseite) - der Text kommt dann ueber die Zwischenablage
- Ereignisquelle HUMig wird beim Start als Administrator angelegt
- Automatische Tests: nicht ladbare Testdatei gilt als Fehler; abgebrochener Release-Lauf reicht die Pruefsummen-Datei nach

## v2.0.120 - 2026-10-11
### Dokumentation
- Anleitung: eigenes Kapitel **Teams-Benachrichtigung** (im Inhaltsverzeichnis) - Einrichten in Teams Schritt fuer Schritt, Eintragen in HUMig, alle Kategorien als Tabelle, geplante Profil-Backups, Sicherheit/Entfernen, Probleme (App fehlt, private Kanaele, Kollegen ohne Benachrichtigung, Bot-Nachrichten loeschen, relay.log)
- README und INSTALL: Abschnitt Teams-Benachrichtigung; INSTALL: Hinweis, dass Test-HUMig.result.txt Daten des PCs enthaelt

## v2.0.119 - 2026-10-11
### Dokumentation
- Anleitung, Zeitplan > Meldung: Ereignisse 1100-1103, Weitergabe nach Teams, Browser-Sperren nur als Hinweis
- README: Zeitplan meldet auch in Ereignisanzeige und Teams

## v2.0.118 - 2026-10-11
### Geaendert
- Browser-Profile (Edge, Chrome, Firefox), die trotz laufendem Browser kopiert werden (geplantes Backup oder *Trotzdem kopieren*): vom Browser gesperrte Dateien (Cookies, Sitzung) sind nur noch ein **Hinweis** statt Fehler - Backup, Windows-Meldung und Teams-Meldung bleiben "erfolgreich". Bei anderen Programmen bleiben nicht gesicherte Dateien ein Fehler
- Knopf *Umzug ...* steht jetzt im Reiter Backup neben *Rueckmeldung*
### Behoben
- Geplantes Backup im Benutzer-Modus: unnoetige Warnung "ProgramData\HUMig nicht absicherbar ()" entfaellt (die Pruefung braucht Administratorrechte)

## v2.0.117 - 2026-10-11
### Teams-Meldung fuer geplante Profil-Backups
- Neue Kategorien je Ziel: *Geplantes Profil-Backup fehlgeschlagen*, *uebersprungen* (Ziel nicht erreichbar), *mit Warnungen* (alle an) und *erfolgreich* (aus); Massenloeschung aus geplanten Profil-Backups wird ebenfalls gemeldet
- Das geplante Backup laeuft weiter im Benutzerkonto und kennt die Webhook-Adressen nicht: es schreibt ein Ereignis ins Anwendungsprotokoll (Quelle HUMig, 1100 OK, 1101 Warnung, 1102 Fehler, 1103 uebersprungen)
- Eine Aufgabe unter SYSTEM (`\HUMig\Teams-Meldung Profil-Backups`) reagiert darauf (und prueft stuendlich), liest den Stand aus den Zeitplan-Dateien und meldet neue Laeufe an die Ziele - je Zeitplan hoechstens alle 10 Minuten, Texte aus Benutzer-Dateien werden entschaerft
- Wird beim Speichern der Einstellungen eingerichtet bzw. entfernt; Skript geschuetzt in `%ProgramData%\HUMig\Notify\relay.ps1`, beim Start von HUMig als Administrator aktualisiert, Protokoll `relay.log`
### Automatische Tests
- Meldung je Status und Kategorie, Massenloeschung, Entschaerfen von Texten, Faelligkeit (neu, jung, hoechstens alle 10 Minuten), zusammengesetztes SYSTEM-Skript

## v2.0.116 - 2026-10-11
### Teams-Benachrichtigung: mehrere Ziele
- Bis zu 10 Ziele (Chat oder Kanal) je PC, jedes mit Name, eigener Webhook-Adresse und eigenen Kategorien - nicht jeder bekommt alles (z.B. Fehler an den Kanal, Erfolg mit Details nur an den eigenen Chat)
- Einstellungen > Allgemein: Auswahlliste der Ziele, *Neues Ziel*, *Test senden* an das gewaehlte Ziel, *Entfernen* loescht nur das gewaehlte Ziel (sofort)
- Geplante Server-Backups schicken je Ziel eine Nachricht mit den dort eingeschalteten Punkten; im Aufgaben-Protokoll steht das Ergebnis je Ziel
- Die bisherige Adresse wird als Ziel "Standard" mit ihren Kategorien uebernommen; alle Ziele liegen verschluesselt in einem Wert (nur Administratoren/SYSTEM)
### Automatische Tests
- Verteilung an mehrere Ziele nach Kategorie, Pruefung der Ziele (Name, doppelt, Adresse, Hoechstzahl), Aenderungserkennung im Einstellungsfenster

## v2.0.115 - 2026-10-11
### Teams-Benachrichtigung: Kategorien
- Einstellungen > Allgemein > Teams-Benachrichtigung: jede Kategorie einzeln ein-/ausschaltbar - Server-Backup fehlgeschlagen, mit Warnungen, erfolgreich, Plattenzustand (SMART), Erinnerungen Plattenwechsel/Archiv, Speicherplatz knapp, Massenloeschung, Details
- Geplante Server-Backups: eine Nachricht je Lauf mit allen eingeschalteten Punkten; Details zeigen, was gesichert wurde, Dauer, Datenmenge, freien Platz der Backup-Platte und die Versionen auf der Platte (Anzahl, aelteste, neueste)
- Neu: Warnung "Speicherplatz knapp", wenn weniger frei ist als die naechste Sicherung braucht oder unter 10 % (die Windows Server-Sicherung loescht dann bald die aeltesten Versionen)
- Der bisherige Haken "auch erfolgreiche melden" wird als Kategorie *Server-Backup erfolgreich* uebernommen
- Anleitung: Einrichtung mit den aktuellen Workflow-Vorlagen (Chat/Kanal), private Kanaele gehen nicht, App im Teams Admin Center freigeben
### Automatische Tests
- Kategorien, Meldung je Lauf (Erfolg/Fehler/Plattenzustand/Erinnerung/Speicherplatz, Details ein/aus)

## v2.0.114 - 2026-10-11
### Neu: Umzugs-Assistent
- Knopf *Umzug ...* oben rechts: Schritt fuer Schritt alter PC und Benutzer, Vorab-Pruefung, Backup, neuer PC und Zielbenutzer, Restore (Backup wird automatisch markiert, fehlende Programme zuerst), Checkliste und Abschluss
- Nach Backup und Restore geht es automatisch zum naechsten Schritt; warnt, wenn im Hauptfenster gerade der falsche PC/Benutzer gewaehlt ist
- Fortsetzbar: der Stand liegt in `%APPDATA%\HUMig\umzug.json` - nach Schliessen oder Neustart von HUMig geht es dort weiter
### Automatische Tests
- Assistent: Stand speichern/fortsetzen, Ende von Backup/Restore

## v2.0.113 - 2026-10-11
### Behoben
- *Rueckmeldung* (GitHub-Issue) und andere Links (Quelle, Lizenz, eigene Links im Reiter Werkzeuge, Quellen im Katalog-Editor, ADK) oeffnen direkt im Standard-Browser - ueber den Explorer kam die Adresse teils verfaelscht an und GitHub meldete "Seite nicht gefunden"

## v2.0.112 - 2026-10-11
### Einstellungen
- Allgemein: Beschriftung "Backups aufbewahren (Tage)" steht jetzt bei der richtigen Zeile (Tage + Anzahl je PC/Benutzer)
- USMT-Ordner: eingetragener Ordner wird auch mit `amd64` bzw. `USMT\amd64` darunter gefunden; existiert er nicht oder liegt dort keine scanstate.exe, steht das als ACHTUNG unter dem Feld (bisher nur "gefunden:" mit einem anderen Ordner)

## v2.0.111 - 2026-10-11
### Start
- HUMig kommt beim Start immer in den Vordergrund (auch nach UAC-Abfrage, ueber den Starter oder nach einem Update-Neustart) - bisher blieb das Fenster oft hinter anderen Fenstern

## v2.0.110 - 2026-10-11
### Behoben
- *Zusaetzliche Ordner* und *Pfade ausschliessen*: die Ordnerauswahl zeigte die Ordner (Desktop, Downloads ...) des Kontos, unter dem HUMig laeuft - bei eigenem Admin-Konto also die falschen. Sie startet jetzt im Profil des gewaehlten Benutzers mit dem Baum ab *Dieser PC*; bei einem anderen PC ueber die Admin-Freigabe, uebernommen wird der Pfad am Quell-PC (C:\...)

## v2.0.109 - 2026-10-11
### Behoben
- Protokolle, Berichte und Anleitung: Windows 11 fragte trotz 2.0.107 weiter "Waehlen Sie eine App aus". HTML-Dateien werden jetzt direkt mit dem Standard-Browser gestartet (Browser-Zuordnung https, auch neuere Windows-11-Speicherung), nicht mehr ueber die .html-Zuordnung; Rueckfall Edge
### Automatische Tests
- Befehlszeile zum Oeffnen im Browser

## v2.0.108 - 2026-10-11
### Kleinigkeiten
- Reiter Restore: *Ordner oeffnen* oeffnet ohne markiertes Backup den Backup-Ordner (bisher passierte nichts)
- Ausgabe/HUMig.log: Zusaetzliche Ordner stehen nur noch einmal (eingerueckt unter dem Eintrag) statt doppelt

## v2.0.107 - 2026-10-11
### Browser vor Backup/Restore schliessen
- Edge, Chrome und Firefox stehen jetzt in der Abfrage *Programme geoeffnet* (schliessen, notfalls beenden, ueberspringen, trotzdem kopieren). Bisher wurden sie nicht gefragt, gesperrte Dateien (Cookies, Sitzungen) fehlten und das Modul stand auf Fehler
- Ohne Abfrage (geplantes Backup, Mehrfachaktion) werden Browser-Profile trotzdem kopiert (neues Modul-Feld `CloseDefault`), damit sie nicht ausgelassen werden, wenn der Browser im Hintergrund laeuft
### Protokolle oeffnen
- Laeuft HUMig unter einem eigenen Admin-Konto, oeffnen Berichte (Backup, Restore, Server-Backup, Host-Konfiguration, Uebersicht, Zeitplan) und die Anleitung mit dem Standard-Browser des am PC angemeldeten Benutzers - bisher fragte Windows jedes Mal, womit
### Automatische Tests
- Browser-Abfrage und Standard ohne Abfrage

## v2.0.106 - 2026-10-11
### Fortlaufendes Backup: Auswahl geaendert
- Aus *Zusaetzliche Ordner* herausgenommene Ordner werden nach `_GELOESCHT` beiseitegelegt (Grund "nicht mehr ausgewaehlt") und nicht mehr zurueckgespielt. Jeder Ordner behaelt seinen festen Platz im Backup (`FOLDER<n>`) - bisher wurde neu durchnummeriert, ein herausgenommener Ordner aus der Mitte vermischte den Inhalt mit dem naechsten
- Seit dem letzten Lauf neu ausgeschlossene Pfade (*Pfade ausschliessen*, *Grosse Dateien*): der alte Stand wird beiseitegelegt, bisher spielte der Restore ihn wieder ein
- Diesmal nicht angehakte Module: Hinweis im Protokoll (alter Stand bleibt im Backup-Ordner, wird nicht zurueckgespielt)
- *Im Backup suchen*: Originalort auch fuer beiseitegelegte Dateien herausgenommener Ordner
### Behoben
- Startseite: Server-Backup zeigte "noch keine erfolgreiche Sicherung" und "Archiv faellig", obwohl es erfolgreiche Laeufe gab (Verlaufsliste wurde als ein Eintrag gelesen). Sie liest jetzt auch den Verlauf auf allen lokalen Laufwerken und wird nach *Aktualisieren* im Reiter Server-Backup neu berechnet
- Gleicher Fehler bei den Erinnerungen in der Teams-Benachrichtigung des geplanten Server-Backups und bei der geschaetzten Dauer in der Zeitplan-Pruefung
### Automatische Tests
- Feste Nummern der Zusaetzlichen Ordner, neu ausgeschlossene Pfade, Listen-Rueckgaben (Regression)

## v2.0.105 - 2026-10-11
### Protokoll: Zusaetzliche Ordner
- Backup- und Restore-Protokoll nennen je zusaetzlichem Ordner den Pfad mit Dateien und Groesse (bisher nur "1 Ordner, 954,5 MB"); mehrzeilige Details werden im Protokoll als eigene Zeilen dargestellt

## v2.0.104 - 2026-10-11
### Restore: zuerst Programme, dann Einstellungen
- *Restore starten* prueft zuerst die Programme am Ziel. Fehlen installierbare Programme aus dem Backup (Softwareverteilung oder WinGet), fragt HUMig: zuerst installieren und danach automatisch zurueckspielen, nur Restore oder abbrechen. Microsoft empfiehlt, Programme vor dem Zurueckspielen der Einstellungen zu installieren
- Programm-Module, deren Programm am Ziel (noch) fehlt, werden ausgelassen (Konsole, Protokoll, Checkliste). Danach sind nur diese Programm-Module angehakt - Programm installieren, *Restore starten*: der 2. Lauf spielt nur noch die Programm-Einstellungen zurueck
- Kontrolle nach dem Restore: je Ordner Backup und Ziel vergleichen (nur auflisten), fehlende Dateien beim Ordner im Protokoll, als Liste `Restore_<PC>_<Zeit>_Fehlende.txt` und in der Checkliste
- Beides abschaltbar: Einstellungen > Restore
### Live-Anzeige
- Waehrend Backup, Restore und Server-Backup: Lesen/Schreiben des Kopiervorgangs (MB/s, auch bei Netzwerkzielen), CPU und Arbeitsspeicher mit Verlauf der letzten 60 Sekunden; am Ende Durchschnitt, Spitze und Menge
### Server-Backup: Plattenzustand (SMART)
- Gesundheitsstatus der USB-Platten (Windows) und, wenn das Gehaeuse sie durchreicht, Temperatur, Betriebsstunden, nicht behebbare Fehler, Abnutzung - automatisch beim Oeffnen/Aktualisieren und nach jeder Sicherung, Knopf *Plattenzustand pruefen*
- Letzte 30 Messungen je Platte (`Config\ServerBackup\disk-health.json`), nicht angesteckte Platten zeigen den letzten Stand. Warnung/Defekt: Hinweis im Reiter, auf der Startseite, im Bericht, Lauf mit Status Warnung
### Teams-Benachrichtigung
- Ueber einen Teams-Workflow (Webhook): geplante Server-Backups mit Fehler/Warnung, Plattenzustand, Erinnerungen (Platte wechseln, Archiv faellig), auf Wunsch auch erfolgreiche; Massenloeschung bei Backups als Administrator. Einstellungen > Allgemein, mit *Test senden*
- Die Adresse wird nur auf dem jeweiligen PC gespeichert: verschluesselt (DPAPI) in `HKLM\SOFTWARE\HUMig\Notify`, nur fuer Administratoren/SYSTEM lesbar, nie im Tool-Ordner oder in Logs
### Behoben
- Startseite: die Knoepfe *Oeffnen* gingen ueber die ganze Breite
### Automatische Tests
- Fehlende Programme/Programm-Module, Kontrolle nach dem Restore, Plattenzustand, Teams-Nachricht

## v2.0.103 - 2026-10-11
### Neu: Reiter Status (Startseite)
- Alles auf einen Blick: offene Hinweise, Backup-Zeitplaene (letzter Lauf, letzter Erfolg, naechster Lauf), letzte Backups je PC und Benutzer, Server-Backup (letzte Sicherung, Alter je Platte, Archiv faellig), App-Updates der letzten 7 Tage. Abschaltbar unter Einstellungen > Allgemein
- Hinweise beim Start (auch bei ausgeblendetem Reiter in der Ausgabe): Backup-Zeitplan seit 8 Tagen ohne Erfolg, fehlgeschlagen oder Aufgabe fehlt; Server-Backup-Platte laenger nicht gesichert als die Warnfrist des Profils (Plattenwechsel-Erinnerung); Archiv faellig; Massenloeschung erkannt
- Zeitplaene merken sich den letzten erfolgreichen Lauf (`LastSuccess`)
### Benutzer-Auswahl
- Ungefaehre Profilgroesse hinter dem Benutzer (aus dem letzten Backup oder der letzten Messung) und Ampel daneben: gross, knapp, passt nicht aufs Backup-Ziel
### Behoben
- Nach *Markierte ausschliessen* (Grosse Dateien) oder geaenderten Ausnahmen zeigten Vorab-Pruefung und Summe noch die alte Groesse. Jetzt gilt die Messung als veraltet und wird bei der Vorab-Pruefung neu ermittelt
- Text der Summe beim Messen: Registry, Windows-Einstellungen (USMT), Treiber und Schriftarten werden mitgesichert, nur ihre Groesse ist vorab nicht messbar (bisher stand "ohne USMT")
### Automatische Tests
- Startseite/Hinweise: Zeitplaene, Server-Platten, Archiv, Massenloeschung, App-Updates

## v2.0.102 - 2026-10-11
### Schutz vor Massenloeschung (Verschluesselungstrojaner)
- Fehlen in einem gesicherten Ordner auf einmal ungewoehnlich viele Dateien (Standard: mehr als 20 % und mindestens 50), legt das fortlaufende Backup dort nichts beiseite und warnt deutlich - das ist ein typisches Zeichen fuer einen Verschluesselungstrojaner (oder einen verschobenen Ordner). Warnung im Protokoll, als Benachrichtigung des Zeitplans, in der Backup-Liste und beim Restore. Schwelle: Einstellungen > Allgemein (0 = aus)
### Geloeschte Dateien - Bedienung
- Backup-Liste: neue Spalte *Geloescht* (Anzahl und Groesse der beiseitegelegten Dateien, *ALARM Massenloeschung*)
- Restore: Hinweis in der Info-Zeile, im Protokoll und in der *Vorschau*, wie viele beiseitegelegte Dateien nicht zurueckgespielt werden
- *Im Backup suchen*: Knopf *An Originalort zurueck* - markierte Treffer (auch geloeschte) an ihren urspruenglichen Ort auf den gewaehlten Computer, bei gewaehltem Benutzer in dessen Profil; vorhandene Dateien werden nie ueberschrieben
- *Geloeschte leeren* aktualisiert die Anzeige in der Backup-Liste

## v2.0.101 - 2026-10-11
### Fortlaufendes Backup: geloeschte Dateien
- Am Quell-PC geloeschte Dateien werden im weitergefuehrten Backup nach `_GELOESCHT\<Datum_Zeit>` verschoben (beiseitegelegt). Der Restore bringt damit nur noch den aktuellen Stand zurueck, verloren geht nichts. Bisher blieben sie im Backup und kamen beim Restore wieder
- Erkennung per Robocopy-Vergleich (nur auflisten) mit denselben Ausschluessen wie beim Backup - ausgeschlossene Dateien, Nur-Cloud-Dateien und Cloud-Ordner werden nie angefasst. Nur nach fehlerfreiem Kopieren; jede Datei wird an der Quelle einzeln nachgeprueft, bei jedem Zweifel (kein Zugriff, Netzwerkfehler) bleibt sie
- Beiseitegelegte Dateien werden nach 90 Tagen entfernt (Einstellungen > Allgemein, 0 = nie)
- Reiter Restore: neuer Knopf *Geloeschte leeren* (mit Rueckfrage, zeigt Anzahl, Groesse und Zeitraum)
- *Im Backup suchen*: Haekchen *Mit geloeschten*, Spalte *Geloescht (erkannt)*
- Pruefsummen-Katalog, *Backup pruefen* und *Vergleichen* zaehlen `_GELOESCHT` nicht zum Backup
### Behoben (Windows PowerShell 5.1)
- Restore *Zusaetzliche Ordner* mit zwei oder mehr gesicherten Ordnern: die Ordner wurden nicht gefunden (`ConvertFrom-Json` gibt ein JSON-Array unter PS 5.1 als ein Objekt aus - gleicher Fehler wie in v2.0.100 beim Update-Journal). Ebenso korrigiert: Restore und Anzeige gesicherter Aufgaben (Aufgabenplanung) mit mehreren Aufgaben
- Automatischer Test sucht kuenftig im ganzen Code nach diesem Muster
### Oberflaeche
- Der zuletzt gewaehlte Reiter wird gemerkt und beim naechsten Start wieder geoeffnet (pro Windows-Benutzer)
### Automatische Tests
- Neue Tests: Erkennen und Beiseitelegen geloeschter Dateien (inkl. Ausschluesse und Cloud-Ordner), nicht erreichbare Quelle, Aufbewahrung, Robocopy-Zusammenfassung deutsch/englisch

## v2.0.100 - 2026-10-10
### Update (Pull.ps1)
- Wiederherstellung nach einem abgebrochenen Update funktionierte unter Windows PowerShell 5.1 nicht, sobald mehr als eine Datei im Journal stand (`ConvertFrom-Json` gibt ein Array als ein einziges Objekt aus - die Schleife lief einmal mit allen Pfaden zusammen und stellte nichts zurueck, das Journal wurde trotzdem geloescht). Jetzt wird jede Datei einzeln zurueckgestellt; das Journal wird nur geloescht, wenn das gelungen ist.
- Wiederholungen beim Ersetzen sichern die bisherige Datei nicht mehr doppelt; scheitert eine Datei endgueltig, wird ihre Sicherung sofort zurueckgestellt.
- Automatischer Test des Update-Wegs jetzt mit zwei Dateien im Journal.
- **Wirkt verzoegert:** Ein Update laeuft immer mit dem bisher installierten Pull.ps1 - die Korrektur greift ab dem naechsten Update nach 2.0.100.

## v2.0.99 - 2026-10-10
### Sicherheit und Datenverlust (aus der externen Code-Pruefung)
- Server-Backup *Platte einrichten*: unmittelbar vor dem Loeschen wird geprueft, dass unter der Nummer noch dieselbe Platte steckt (ID, Seriennummer, Groesse, Modell) und keine VM-Dateien auf ihr liegen - sonst Abbruch ohne Loeschen. VM-Dateien werden jetzt auch ueber Bereitstellungspunkte und Volumes ohne Laufwerksbuchstaben erkannt (inkl. Snapshot- und Smart-Paging-Ordner); ist die VM-Liste nicht lesbar, bricht HUMig ab statt die Platte anzubieten
- *Alte Backups* / Aufbewahrung im Zeitplan: gezaehlt werden nur brauchbare Backups (OK/Warnung). Das neueste brauchbare je PC und Benutzer wird nie vorgeschlagen, abgebrochene/fehlerhafte nur, wenn es ein neueres brauchbares gibt, unvollstaendige nie. Liste und Rueckfrage zeigen den Status, die Rueckfrage warnt extra vor dem neuesten brauchbaren Backup
- Restore *Zusaetzliche Ordner*: Pfade im Profil des Quell-Benutzers werden ins Profil des Zielbenutzers umgeschrieben; Ziele im Profil eines anderen Benutzers gehen nach `Profil\Zusaetzliche Ordner`; Ziele im OneDrive-/SharePoint-Ordner des Zielbenutzers nach `Profil\OneDrive-Wiederherstellung` (neuere Cloud-Versionen werden nicht mehr ueberschrieben). Cloud-Unterordner, die beim Backup erkannt wurden, werden jetzt auch hier ausgelassen
- Backup-Ordner, die selbst eine Verknuepfung (Junction/Symlink) sind, erscheinen nicht mehr in der Backup-Liste; Loeschen entfernt nur den Link
### Automatische Tests
- Neue Tests fuer Aufbewahrung, Verknuepfung als Backup-Ordner und die Pruefung vor dem Loeschen einer Platte

## v2.0.98 - 2026-10-10
### Update und Releases
- Versionsnummer steht nur noch in `Config\version.json` (HUMig, Backup- und Server-Backup-Zeitplan lesen sie dort)
- Neue Versionen legen die automatischen Tests selbst als Vorab-Release (Kanal Test) an - Text aus diesem CHANGELOG, Pruefsummen-Datei angehaengt, Update-Weg getestet, nur die letzten 10 Releases bleiben
- Herausgeber: Rechtsklick auf *Update* > *Release freigeben* - neuestes signiertes Vorab-Release wird nach erneuter Signaturpruefung in den Kanal Stabil gestellt
### Start
- HUMig laeuft je Programmordner nur einmal (Admin- und Benutzer-Modus zusammen); ein zweiter Start meldet das
- Liegt ein Update-Journal (Update laeuft oder wurde abgebrochen), startet HUMig nicht, sondern bietet an, das Update neu auszufuehren
### Automatische Tests
- Pruefung: `Config\version.json` gueltig und im CHANGELOG ein Abschnitt dazu

## v2.0.97 - 2026-10-10
### Update (Pull.ps1)
- Ersetzen mit Ruecksicherung: jede bisherige Datei wird erst zu `*.pullold` umbenannt, die Liste steht in `Config\pull-journal.json`. Ist eine Datei gesperrt, wird alles zurueckgestellt (bisher konnte ein Teil schon ersetzt sein). Bricht ein Update hart ab, stellt der naechste Start von Pull.ps1 die bisherigen Dateien wieder her
- Dateien, die es in der neuen Version nicht mehr gibt, werden entfernt - nur solche, die frueher per Update installiert wurden (neue Liste `FileList` in `installed.json`). Config, Logs, BACKUPS, BIN, Software-/Treiberverteilung und eigene Dateien bleiben immer unberuehrt
- Gespeicherter Token wird abgelehnt (HTTP 401): einmal ohne Token versuchen, bevor nach einem neuen gefragt wird
- Hinweis: ein Update laeuft immer mit dem Pull.ps1 der bereits installierten Version - die Ruecksicherung gilt ab dem Update nach v2.0.97, das Entfernen alter Dateien ab dem Update danach (erst dann gibt es die Liste)
### Automatische Tests
- Update-Weg: zweiter Lauf als Update ueber die bestehende Installation (abgebrochenes Update wird zurueckgestellt, veraltete Datei entfernt, Config/eigene Dateien/Pfade ausserhalb unberuehrt, keine Reste)
- (enthaelt v2.0.96: Absicherung von `%ProgramData%\HUMig`, Pruefung der Profil-Sicherungen)

## v2.0.96 - 2026-10-10
### Sicherheit (aus einer externen Code-Pruefung)
- `%ProgramData%\HUMig` wird am jeweiligen PC vor jeder Nutzung abgesichert: Besitzer Administratoren, schreiben nur SYSTEM und Administratoren, Benutzer nur lesen; Verknuepfungen (Junction/Symlink) darin werden entfernt, ohne ihr Ziel anzuruehren. Bisher erbte der Ordner die ProgramData-Rechte - Standardbenutzer konnten dort Dateien anlegen und z. B. das Skript des App-Update-Zeitplans austauschen, das als SYSTEM laeuft
- App-Updates: das Zeitplan-Skript `auto.ps1` wird bei jedem Zugriff auf den Stand der HUMig-Version gebracht (ersetzt auch ein veraendertes Skript)
- Anmelde-Aktionen nach dem Restore: eigener Ordner je Lauf (`ProgramData\HUMig\FirstLogon`), nur fuer den Zielbenutzer lesbar; das bisher vergebene Loeschrecht auf den ganzen Ordner entfaellt
- *Profil zurueckholen* bietet nur noch Sicherungen an, die *Profil erneuern* selbst so anlegt (SID, Profilordner direkt im Profilverzeichnis, .reg nur mit dem ProfileList-Eintrag dieser SID); die Rueckfrage zeigt die SID
- Vermerke geladener Benutzer-Registry (`HiveMounts`) werden nur im abgesicherten Ordner geschrieben und ausgewertet
- Neue automatische Tests fuer die Absicherung und die Pruefung der Profil-Sicherungen

## v2.0.95 - 2026-10-05
### Lizenz
- LICENSE: englische Fassung ergaenzt (Uebersetzung, im Zweifel gilt die deutsche Fassung) - Inhalt unveraendert

## v2.0.94 - 2026-10-05
### Geaendert
- Erkannte Programme (Gruppe *Programme*) werden nur noch angehakt, wenn die gewaehlte Vorlage sie enthaelt: *Standard* = keine (von Hand anhaken), *Komplett* = alle, eigene Vorlage = die gespeicherten. Vorher waren beim Start alle erkannten Programme angehakt, nach einem Vorlagenwechsel nicht mehr

## v2.0.93 - 2026-10-05
### Behoben
- Gerade signiertes Release wurde bis zu einer Minute als *nicht signiert* angezeigt (Update / *Andere Version* verweigerte die Installation, erst nach erneutem Signieren ging es): GitHub liefert die Release-Liste mit 60 Sekunden Zwischenspeicher - HUMig und Pull.ps1 fragen die Liste jetzt immer frisch ab
- (enthaelt v2.0.92: Update im Benutzer-Modus, README neu gegliedert, Anleitung USMT-Hinweis)

## v2.0.92 - 2026-10-05
### Benutzer-Modus
- Der Knopf *Update* ist jetzt auch im Benutzer-Modus sichtbar und wird bei einer neuen Version gelb. Installieren fragt nach der Anmeldung eines Administrators (UAC); danach startet HUMig wieder im Benutzer-Modus (auch wenn die Abfrage abgelehnt wird)
### Dokumentation
- Anleitung: Hinweis bei *Vorlagen* - ist USMT nicht eingerichtet, Haken entfernen und als eigene Vorlage speichern; ohne Adminrechte (Benutzer-Modus) ist das nicht noetig
- Anleitung: Feld-Referenz fuer eigene Katalog-Eintraege (aus dem README hierher verschoben)
- README neu gegliedert und deutlich gekuerzt (Schnellstart, Inhalt, kurze Kapitel; Details in der Anleitung)

## v2.0.91 - 2026-10-05
### Vorlagen
- Eingebaut sind nur noch **Standard** und **Komplett**. Standard hakt jetzt an: Profil, Daten auf C:\, Edge, Chrome, Firefox, Office, Office-Registry, Taskleiste, Desktop-Symbole, Startmenue-Pins, Schnellzugriff, WLAN, Ordnerfreigaben, Netzlaufwerke, Netzwerkdrucker, USMT, Aufgabenplanung, Info (ODBC nicht mehr)
- Ohne gemerkte Vorlage (erster Start, oder die gemerkte gibt es nicht mehr) wird Standard gewaehlt
- Neu: Knopf **Als Vorlage speichern ...** neben *Alle*/*Keine* - angehakte Module unter eigenem Namen speichern. Rechtsklick auf die Vorlagen-Liste: *Umbenennen*, *Mit aktueller Auswahl ueberschreiben*, *Loeschen* (nur eigene Vorlagen). Gespeichert in Config\modules.json, bleibt bei Updates erhalten
- Die Vorlagen Nur Browser + Office, Neuer PC, Notebook, Buero-PC und Minimal sind entfallen - bei Bedarf als eigene Vorlage anlegen
### Oberflaeche
- Reiter *Werkzeuge*: Abschnitts-Ueberschriften groesser

## v2.0.90 - 2026-10-03
### Neu: Katalog-Statistik
- Nach jedem Backup vermerkt HUMig je Katalog-Programm und PC/Benutzer, ob die Pfade des Eintrags Daten hatten (gefunden / teilweise / nicht vorhanden) - `Katalog-Statistik.json` im Backup-Ordner, nur lokal, nichts wird gesendet
- Fenster *Programme*: Spalte *Praxis (Backups)*; Knopf *Katalog-Statistik ...* mit allen Programmen (verdaechtige oben), *Aus vorhandenen Backups einlesen* und - als Administrator - *Markierte als geprueft ...* (speichert in Config\apps.json)
- Rueckmeldung (GitHub-Issue/E-Mail) enthaelt die Zahlen je Programm

## v2.0.89 - 2026-10-03
### Dokumentation
- Anleitung: neuer Abschnitt *Ein Programm auf Mitnahme pruefen* (Schritt fuer Schritt: erkennen, nur dieses Modul sichern, Protokoll lesen, am Test-Benutzer/in der Windows-Sandbox zurueckspielen, Rueckmeldung, als Administrator *Geprueft am* setzen)
- (enthaelt v2.0.88: Rueckmeldung-Knoepfe, E-Mail-Rueckmeldung)

## v2.0.88 - 2026-10-03
### Neu
- Gelber Knopf **Rueckmeldung** im Reiter *Backup* (ungepruefte Eintraege der erkannten Programme) und **Rueckmeldung zu Programmen** im Reiter *Restore* (ungepruefte Eintraege des markierten Backups): vorausgefuellte Liste je Programm (passt / fehlte / falscher Pfad)
- Rueckmeldung wahlweise per **E-Mail** ueber das Mailprogramm, ohne GitHub-Konto: Adresse unter *Einstellungen > Allgemein > Rueckmeldung per E-Mail an* (leer = nur GitHub-Issue). Es wird nie etwas automatisch gesendet
- Hinweis in der Konsole nennt jetzt den Weg zum Knopf

## v2.0.87 - 2026-10-03
### Programm-Katalog
- Ungepruefte Eintraege (Dateien/Registry, noch an keinem PC bestaetigt) sind klar als **testweise** gekennzeichnet: `*` bei *Programme erkannt* mit Erklaerung, Zusatz *(ungeprueft)* in der Backup-Liste und im Bericht, eigener Punkt in der Checkliste, Spalte *Geprueft* im Fenster *Programme* (*nein - testweise*)
- Neuer Knopf **Rueckmeldung geben ...** im Fenster *Programme*: oeffnet ein vorausgefuelltes GitHub-Issue zu den markierten Eintraegen (nichts wird automatisch gesendet)
- Advanced IP Scanner, Angry IP Scanner und WinSCP als geprueft markiert (Backup an einem Windows-11-PC)
- RustDesk: Hinweis, dass RustDesk2.toml aus dem Dienst-Profil auch unlock_pin und trusted_devices enthaelt (keine Geraete-ID)

## v2.0.86 - 2026-10-03
### Programm-Katalog (jetzt rund 480 Programme)
- 193 weitere Programme aus einer zweiten, unabhaengig nachgeprueften Recherche: Schulsoftware (Next-Exam, LanSchool, NetSupport School, TI-Nspire, Mathematica, Maple, Moodle Desktop, Barrierefreiheit wie JAWS, Read&Write, SuperNova), HTL/HAK-Fachsoftware (SOLIDWORKS, CATIA, Creo, Archicad, Rhino, Altium, SAP GUI, Dynamics NAV, B&R), Buero und Medien (Adobe-Programme, CorelDRAW, ABBYY, Visio, OneNote, DaVinci Resolve) sowie Helfer; als *ungeprueft* markiert
- reine Hinweis-Eintraege (ohne Dateien, Nacharbeit in der Checkliste) fuer VPN-Clients (WireGuard, Tailscale, Proton VPN, Surfshark, AmneziaVPN, OpenVPN Connect, Cisco Secure Client, GlobalProtect, Sophos Connect), Virenschutz, Kartenleser- und Signatursoftware (A-Trust, ID Austria-Umfeld)
- OpenVPN GUI: Verbindungsprofile des Benutzers (*.ovpn) werden mitgenommen - mit Hinweis, dass sie private Schluessel enthalten
- 23 Korrekturen am Bestand, u. a.: Telegram (tdata ist die angemeldete Sitzung - Backup vertraulich), DBeaver (Kennwoerter mit festem Schluessel, gehen mit), pgAdmin (ab 7.2 im Windows-Passwortspeicher, nicht uebertragbar), FileZilla/WinSCP/mRemoteNG/MobaXterm (Kennwort-Speicherung genau beschrieben), AnyDesk (service.conf mit der ID wird nicht kopiert), Arduino IDE 2 (.arduinoIDE ergaenzt), Claude (MSIX-Pfad, API-Schluessel im Klartext), JetBrains und GitHub Desktop (Erkennung erweitert), Total Commander/XYplorer/Charles/MakeMKV (Lizenz wird uebertragen)
- nicht uebernommen: Eintraege mit geringer Belegsicherheit

## v2.0.85 - 2026-10-03
### Programm-Katalog
- 135 weitere Programme (externe Recherche, Pfade gegen Hersteller-Doku/Quellcode/Forensik-Pfadlisten belegt, WinGet-IDs gegen winget-pkgs geprueft; als *ungeprueft* markiert, Herkunft in den Feldern Confidence/Sources/Note), u. a. Slack, Discord, Telegram, Signal, Opera, Docker Desktop, SSMS, pgAdmin, MySQL Workbench, WinMerge, TortoiseGit/SVN, Veyon, NVDA, calibre, Anki, OrcaSlicer, Kodi
- nicht uebernommen: Eintraege mit geringer Belegsicherheit und VPN-Clients (Konfiguration/Schluessel geraetegebunden)

## v2.0.84 - 2026-10-03
### Geaendert
- Programme: Katalog alphabetisch sortiert (Fenster *Programme*, erkannte Programme in der Konsole, Gruppe PROGRAMME)
- Backup-Protokoll: bei einzelnen Dateien aus dem Benutzerordner (z.B. Advanced IP Scanner) keine Liste ausgelassener Cloud-Ordner mehr

## v2.0.83 - 2026-10-03
### Behoben
- Update/Pull: liefert der Download-Link von GitHub einen Fehler (z.B. *503 Server nicht verfuegbar*), werden Pruefsummen- und Signaturdatei ueber die GitHub-API geladen (gleiche Datei, Echtheit weiter ueber Signatur geprueft)

## v2.0.82 - 2026-10-03
### Programm-Katalog
- WinSCP: WinSCP.ini ist eine Datei in AppData (war als Ordner eingetragen und ging nicht mit)
- mRemoteNG: user.config (LocalAppData) ergaenzt
- RustDesk: Server-Einstellungen (RustDesk2.toml) aus dem Dienst-Profil der installierten Version; eigene ID weiterhin nicht
- Advanced IP Scanner: Favoriten/Aliase/Kommentare (.bin-Dateien im Benutzerordner - vom Profil-Backup sonst ausgenommen)
- Angry IP Scanner: zusaetzlich .java\.userPrefs (Registry bleibt der eigentliche Speicherort unter Windows)
- GeoGebra: Classic 6 (AppData\GeoGebra) und Classic 5 (AppData\GeoGebra 5.0)

## Dokumentation (nach v2.0.81)
- README/Anleitung: Programm-Katalog (rund 140 Programme, *nicht uebertragbar*, Geraete-Identitaeten), App-Updates (Zweitversuch im Benutzerkonto, Fehlercodes als Klartext, Programme mit eigenem Updater als Ausnahme), Backup loeschen (schreibgeschuetzte Ordner, OneDrive)

## v2.0.81 - 2026-10-03
### Behoben
- Backup loeschen in einem OneDrive-Ordner: der Backup-Ordner selbst blieb leer stehen (*Zugriff verweigert*) - OneDrive setzt auf Ordnern das Attribut *Schreibgeschuetzt*, das wird jetzt vor dem Entfernen auch beim obersten Ordner aufgehoben

## v2.0.80 - 2026-10-03
### Behoben
- Backup loeschen in einem OneDrive-Ordner: der zuletzt geleerte Backup-Ordner meldete *Zugriff verweigert* (OneDrive haelt ihn kurz offen) - HUMig wiederholt das Entfernen bis ca. 5 Sekunden und wertet ein bereits vorgemerktes Loeschen als erfolgreich

## v2.0.79 - 2026-10-03
### Programm-Katalog
- rund 100 neue Eintraege (Pfade aus Hersteller-Doku bzw. Quellcode recherchiert, als *ungeprueft* markiert), u. a. Brave, Vivaldi, LibreWolf, Git, GitHub Desktop/CLI, Windows Terminal, PowerToys, Everything, VeraCrypt, KiCad, QGIS, Blender, FreeCAD, PrusaSlicer, Cura, Bambu Studio, Krita, MuseScore, OpenBoard, Wireshark, VirtualBox, JetBrains-IDEs, DBeaver, HeidiSQL, MobaXterm, RustDesk, Citrix Workspace
- Chrome/Edge: gespeicherte Kennwoerter und Cookies stehen jetzt unter *nicht uebertragbar* (an Windows-Konto und PC gebunden)
- Citavi (Einstellungen 6/7), GeoGebra Classic 5, Untis (Lizenz in der .gpn), SMART (Produktschluessel zurueckgeben) ergaenzt
- Geraete-Identitaeten werden absichtlich nicht kopiert (RustDesk-ID, Syncthing-Schluessel, Chrome-Remotedesktop-Host)
### Behoben
- Backup loeschen: Backups in einem OneDrive-Ordner liessen sich nicht vollstaendig loeschen (*Zugriff verweigert* bei Unterordnern) - OneDrive-Ordner wurden wie Verknuepfungen behandelt

## v2.0.78 - 2026-10-03
### Geaendert
- App-Updates: neue Standard-Ausnahmen *Autodesk.Fusion* (aktualisiert sich selbst; WinGet meldet OK, die Version bleibt aber gleich) und *Microsoft.WSL* (ueber WinGet nicht aktualisierbar - als Administrator `wsl --update`). Bestehende Standorte bekommen neue Standard-Ausnahmen einmalig dazu; selbst geloeschte kommen nicht wieder

## v2.0.77 - 2026-10-03
### Behoben
- App-Updates: beim zweiten Versuch im Benutzerkonto (v2.0.76) fehlte die Ergebniszeile in der Konsole - das Ergebnis des ersten Versuchs (als SYSTEM) blockierte die Anzeige

## v2.0.76 - 2026-10-03
### Behoben
- App-Updates: meldet WinGet als SYSTEM *kein installiertes Paket gefunden* (0x8A150014, z. B. WSL - Paket ist nur im Benutzerkonto sichtbar), versucht HUMig dasselbe Programm automatisch noch einmal im Konto des angemeldeten Benutzers
- App-Updates: WinGet-Fehlercodes bei Programmen nur fuer einen Benutzer werden lesbar angezeigt (z. B. 2316632067 -> *Befehl fehlgeschlagen ... (0x8A150003)*), neu u. a. 0x8A150103 *Datei in Benutzung*

## v2.0.75 - 2026-10-03
### Behoben
- App-Updates: Programme nur fuer einen Benutzer - haengt ein Update laenger als 15 Minuten (meist wartet der Installer auf eine Administrator-Bestaetigung, die der Benutzer nicht geben kann), wird es abgebrochen und mit Hinweis gemeldet; die uebrigen Programme laufen weiter (vorher bis zu 3 Stunden Wartezeit)

## v2.0.74 - 2026-10-03
### Behoben
- App-Updates: bei laengeren Installationen (z. B. VirtualBox) erschienen alle bisherigen Zeilen ein zweites Mal in der Konsole - das Protokoll der Hilfsaufgabe wurde nach einem kurz gesperrten Lesezugriff von vorne gelesen

## v2.0.73 - 2026-10-03
### Behoben
- App-Updates, laufende Programme *Schliessen*: Programme ohne Fenster blieben offen (z. B. Dienste wie Surfshark.Service, Hintergrundprogramme im Infobereich wie PowerToys) und wurden uebersprungen. HUMig erkennt jetzt je Prozess *Fenster*, *Hintergrund* oder *Dienst*: Fenster werden wie bisher hoeflich geschlossen, Hintergrundprogramme beendet und nach dem Update im Konto des Benutzers wieder gestartet, Dienste gestoppt und danach wieder gestartet (falls der Installer das nicht schon getan hat)

## v2.0.72 - 2026-10-03 (enthaelt v2.0.71, nicht freigegeben)
### Dokumentation
- INSTALL: Ordnerrechte, App-Updates (Voraussetzungen, PowerShell 7), Platte uebernehmen
- Anleitung: Dateien von HUMig ausserhalb des Tool-Ordners, Einstellung `AclCheckOff`, Katalog-Feld `WingetId`, Hinweis zu HUMig im persoenlichen Ordner
### Behoben
- Werkzeug *Netzwerk / IP-Adresse*: brach auf manchen PCs mit *Exception setting NetAdapter* ab (Windows-Fehler in Get-NetIPConfiguration, z. B. bei Hyper-V-Adaptern) - Werte werden jetzt einzeln gelesen

## v2.0.70 - 2026-10-03
### Restore / Zuverlaessigkeit
- Nach dem Restore wird der **Besitzer** der wiederhergestellten Profil-Ordner auf den Zielbenutzer gesetzt (vorher: Administratoren; stoerte z. B. SSH, manche Browser-Profile, Lizenzpruefungen). Rechte bleiben unveraendert (kein pauschales Grant). Danach Schreibprobe ueber die Rechte auf Desktop, AppData\Roaming und einem Programm-Ordner - Ergebnis im Protokoll
- Benutzer-Registry: HUMig vermerkt am Ziel-PC, wenn es NTUSER.DAT geladen hat. Bleibt sie nach einem harten Abbruch (Task-Manager, Absturz) geladen, wird sie beim naechsten Start bzw. vor dem naechsten Laden entladen - nur wenn der Benutzer nicht angemeldet ist und das ladende HUMig nicht mehr laeuft (Fernzugriff: nach 24 h). Der Vermerk wird beim erfolgreichen Entladen geloescht

## v2.0.69 - 2026-10-03
### Geaendert
- Ordnerrechte absichern: Logs- und Backup-Ordner im HUMig-Ordner werden beim Zuruecksetzen ausgelassen (enthalten keinen Code; grosse Backup-Ordner haetten sonst lange gedauert)

## v2.0.68 - 2026-10-03
### Sicherheit / Zuverlaessigkeit
- **Ordnerrechte**: HUMig prueft beim Start als Administrator, ob Nicht-Administratoren im HUMig-Ordner schreiben oder Dateien anlegen duerfen (z. B. unter C:\Tools Standard), und bietet an abzusichern (Vererbung aus, Administratoren + SYSTEM Vollzugriff, Benutzer Lesen; Logs und Backup-Ordner im HUMig-Ordner bleiben fuer den Benutzer-Modus beschreibbar, nur eigene Dateien). *Abbrechen* = nie mehr fragen
- **Nach-Skript** (Restore) laeuft nur, wenn die Skriptdatei nicht fuer Nicht-Administratoren beschreibbar ist
- Backup: nicht gesicherte Dateien machen Modul und Backup immer **rot** (Fehler), nie nur gelb
- Restore aus einem Backup mit Fehlern oder einem abgebrochenen Backup: eigene Rueckfrage mit den betroffenen Modulen
- Weitergefuehrtes Backup: Bericht nennt je Modul die Dateien, die nur noch im Backup liegen (an der Quelle geloescht/verschoben)
- Schliessen waehrend Server-Backup: *wbadmin stop job* nur noch, wenn HUMigs eigene Sicherung laeuft (nicht beim Warten auf eine fremde)
- Schliessen waehrend eines Vorgangs: HUMig wartet bis 30 s auf das Aufraeumen (Benutzer-Registry entladen, Dienste starten)
- Robocopy: klare Fehlermeldung, falls die Befehlszeile durch sehr viele Ausschluesse zu lang wuerde (statt still abgeschnitten)

## v2.0.67 - 2026-10-02
### Neu
- Server-Backup, *Platte einrichten*: **Uebernehmen (ohne Formatieren)** fuer Platten, die schon anders genutzt werden - nur die Bezeichnung wird geaendert (z. B. *My Book* -> *HUMIG-BHAK-1*), nichts geloescht. Rueckfrage mit Belegung, freiem Platz und vorhandenen Ordnern; zweite Warnung, wenn auf der Platte schon eine Windows-Sicherung dieses Hosts liegt (gleicher Ordner *WindowsImageBackup\<Host>*); Hinweis, wenn die Platte frueher von HUMig anders benannt war; schon vergebene Bezeichnung wird abgelehnt

## v2.0.66 - 2026-10-02
### Neu
- App-Updates, *Zeitplaene ansehen*: Spalte *Fortschritt* waehrend eines Laufs (z. B. *12/26: GIMP (11 ok, 1 Fehler)*), Knoepfe *Neu laden* und *Markierte: Protokoll* (Protokoll am Ziel-PC je Programm)
### Geaendert
- Zeitplan: Verlauf wird nach jedem Programm gespeichert (nicht erst am Ende); bei Fehlern steht die Meldung des Installers dabei
- Fehler 0x8A150006 (Installer meldet Fehler) im Klartext

## v2.0.65 - 2026-10-02
### Behoben
- App-Updates: PowerShell 7 liess sich an PCs ohne angemeldeten Benutzer nicht einrichten - WinGet installiert seit PowerShell 7.6 die Store-Variante (MSIX), die als SYSTEM nicht verlaesslich laeuft. HUMig nimmt jetzt ein vorhandenes MSI-PowerShell oder legt eine eigene Kopie aus dem offiziellen ZIP-Paket ab (`Programme\HUMig\PowerShell7`, SHA256 geprueft)
- App-Updates: ein nicht gelesener PC wurde als *0 Update(s)* gemeldet - jetzt *NICHT gelesen* mit Grund

## v2.0.64 - 2026-10-02
### Neu
- **App-Updates an mehreren PCs**: Ziel *Mehrere PCs / EDV-Saal* (AD-Auswahl) - Suchen und Aktualisieren laufen parallel auf allen PCs (WinRM), Liste mit Spalte *PC*, Ergebnis je PC; ist am Ziel-PC niemand angemeldet, wird als SYSTEM mit PowerShell 7 gelesen (PowerShell 7 und WinGet-Modul werden bei Bedarf installiert)
- **App-Updates nach Zeitplan**: geplante Aufgabe *HUMig App-Updates* an den Ziel-PCs (taeglich oder Wochentage, Uhrzeit, PC wecken) - aktualisiert als SYSTEM alle Programme fuer alle Benutzer, Ausnahmen des Standorts gelten; *Zeitplaene ansehen* (naechster/letzter Lauf, Ergebnis, Verlauf uebernehmen, entfernen)
- **Fehlende Programme installieren** ueber WinGet, wenn kein Paket in der Softwareverteilung liegt (Katalog-Feld `WingetId`, fuer 33 Programme vorbelegt)
### Geaendert
- Reiter *App-Updates* steht jetzt neben *Werkzeuge*, *Server-Backup* ganz rechts
- App-Updates: Ergebnis je Programm erscheint sofort (nicht erst am Ende); erfolgreich aktualisierte verschwinden aus der Liste ohne neue Suche
- App-Updates: Fehler *Pruefsumme des Installers passt nicht* (0x8A150011) im Klartext - WinGet installiert dann aus Sicherheitsgruenden nicht

## v2.0.63 - 2026-10-02
### Behoben
- App-Updates: beim Suchen/Aktualisieren im Benutzerkonto ging ein leeres Konsolenfenster auf (Windows 11 / Windows Terminal) - startet jetzt ohne Fenster
- App-Updates: Verlauf zeigte mehrere Laeufe in einer Zeile (und faelschlich FEHLER)
- App-Updates: Bereich bei kurzen Namen (z.B. PuTTY / *PuTTY release ...*) richtig erkannt

## v2.0.62 - 2026-10-02
### Behoben
- App-Updates: Bereich falsch (*nur Benutzer*), wenn der WinGet-Name vom Deinstallations-Eintrag abweicht (z.B. *Adobe Acrobat Reader (64-bit)* / *Adobe Acrobat (64-bit)*, *Mozilla Thunderbird (de)* / *(x64 de)*) - Vergleich ohne Klammerzusaetze, Architektur und Versionsnummern, Teilnamen ab 8 Zeichen

## v2.0.61 - 2026-10-02
### Geaendert
- App-Updates: das WinGet-Modul laeuft als SYSTEM nur unter PowerShell 7 (*This cmdlet is not supported in Windows PowerShell*) - die Liste wird deshalb nur noch im Konto des angemeldeten Benutzers gelesen (sieht alle Programme), der *Bereich* kommt aus dem Deinstallations-Eintrag (Computer/Benutzer); Programme fuer alle Benutzer werden als SYSTEM ueber winget.exe aktualisiert (Ergebnis-Codes im Klartext)

## v2.0.60 - 2026-10-02
### Behoben
- App-Updates: Lesen als SYSTEM schlug fehl, wenn das Modul Microsoft.WinGet.Client nur fuer einzelne Benutzer installiert war - HUMig prueft das jetzt und bietet *WinGet einrichten* an (installiert es fuer alle Benutzer)
- App-Updates: Quellen werden mit der Suche im Benutzerkonto gelesen (vorher leer, wenn HUMig unter einem anderen Administratorkonto lief); hinzufuegen/entfernen als SYSTEM

## v2.0.59 - 2026-10-02
### Behoben
- App-Updates: Suche brach mit *Failed to create instance: -2147023174* ab, wenn HUMig unter einem anderen Administratorkonto lief als der angemeldete Benutzer (WinGet ist pro Benutzer registriert)
### Geaendert
- App-Updates lesen und aktualisieren jetzt ueber einmalige geplante Aufgaben: als **SYSTEM** (Programme fuer alle Benutzer, ohne UAC) und im Konto des **oben gewaehlten, angemeldeten Benutzers** (auch nur fuer ihn installierte Programme) - neue Spalte *Bereich*

## v2.0.58 - 2026-10-02
### Neu
- **Reiter App-Updates (WinGet)**: installierte Programme dieses PCs aktualisieren - Liste mit Haken (installiert/neu/Quelle/Paket-ID), *Angehakte* bzw. *Alle aktualisieren* (still, nacheinander), laufende Programme werden vorher erkannt (schliessen / notfalls beenden / nicht aktualisieren), Ergebnis je Programm mit Fehlertext und Neustart-Hinweis, Verlauf
- **Ausnahmen je Standort** (Muster auf Paket-ID oder Name, mit Grund) - werden nie aktualisiert; vorbelegt: Edge, Chrome, Teams, Office, OneDrive (aktualisieren sich selbst) und Pruefungssoftware (Next-Exam, Safe Exam Browser)
- **Quellen je Standort** (Standard nur *winget*), eigene Quelle hinzufuegen/entfernen
- **WinGet einrichten**: Modul Microsoft.WinGet.Client (PowerShell Gallery, alle Benutzer) installieren und WinGet fuer das Konto registrieren/reparieren
- Programme ohne bekannte Version nur auf Wunsch (Zuordnung unsicher)

## v2.0.57 - 2026-10-02
### Neu
- Zeitplan (normales Backup): **USB-Laufwerk nach der Sicherung auswerfen** - Schutz vor Verschluesselungstrojanern; auch ohne Administratorrechte, auch nach einem Fehler; nur bei USB-/Wechsellaufwerk als Ziel (nicht Systemplatte, nicht Netzwerkpfad). Klappt es nicht, endet der Lauf mit Warnung und Grund. Verwaltung: neue Spalte *Danach*

## v2.0.56 - 2026-10-01
### Behoben
- *Release signieren*: Konsole zeigt je Release eine eigene Zeile (statt einer Sammelzeile)
- Info-Fenster: Zeilen werden umgebrochen statt abgeschnitten; Version, Kanal und Pruefung je in eigener Zeile; Fingerabdruck gekuerzt
- Versionsliste: Spalte *Aenderungen* ohne Formatierungszeichen (`**`)

## v2.0.55 - 2026-10-01
### Neu
- **Nur signierte Updates** (Standard): der Herausgeber signiert jedes Release; HUMig und `Pull.ps1` installieren nur Releases mit gueltiger Signatur des eingebauten Zertifikats - nichts einzustellen. Eine Version, die jemand anderer auf GitHub ablegt, wird abgelehnt
- Neue Versionen werden erst nach der Signatur angeboten (Update-Knopf, Kanal Stabil/Test); Versionsliste: Spalte *Signatur*, nicht signierte Versionen sind nicht installierbar
- **Release signieren**: Rechtsklick auf *Update* > *Release signieren (Herausgeber)* - nur sichtbar auf dem PC mit dem privaten Schluessel; signiert alle Releases mit Pruefsumme ohne Signatur, prueft und laedt hoch (Token mit Schreibrecht wird einmalig abgefragt und verschluesselt gespeichert)
- Eigene Quelle (eigenes Repo): eigener Fingerabdruck unter Einstellungen > Update
### Geaendert
- Einstellungen > Update: *Nur signierte Updates annehmen (empfohlen)* ist eingeschaltet; Ausschalten nur nach Rueckfrage; Branch-Modus nur ohne Signaturpflicht
- `Config\update.json`: `AllowUnsigned` statt `RequireSignature`; der eingebaute Fingerabdruck wird nicht in die Datei geschrieben
- Automatische Tests: Selbsttest blockiert jetzt (Fehler = Test fehlgeschlagen)
### Hinweis
- Von v2.0.52 und aelter: einmal auf *Update* klicken - danach gilt die Signaturpruefung automatisch

## v2.0.54 - 2026-10-01
### Behoben
- Cloud-Ordner sichern (nur lokale Dateien): relative Pfade werden beim Durchlaufen gebildet - funktionierte nicht, wenn der Ordnerpfad in Kurzform (8.3, z.B. `C:\Users\LANGER~1\...`) angegeben war (gefunden durch die automatischen Tests)
- Selbsttest: Modul-Handler *DesktopIconPositions* war in der Pruefliste nicht eingetragen

## v2.0.53 - 2026-10-01
### Neu
- **Update ueber Releases mit Kanal**: *Stabil* (Standard, nur freigegebene Versionen - fuer Server und Schul-PCs) oder *Test* (neue Versionen vor der Freigabe) - Einstellungen > Update bzw. Rechtsklick auf *Update*
- **Vorversion / bestimmte Version installieren**: Rechtsklick auf *Update* > *Andere Version / Vorversion installieren ...* (Liste mit Kanal, Datum, Pruefsumme, Aenderungen); `Pull.ps1 -Version x.y.z`
- **Pruefsumme**: jedes Release bekommt `HUMig-files.sha256` (SHA256 aller Dateien); das Update laedt zuerst alle Dateien, prueft sie und ersetzt erst dann - bei einer Abweichung bleibt alles unveraendert
- **Signatur (in Vorbereitung)**: *Nur signierte Updates annehmen* + Fingerabdruck des eigenen Code-Signatur-Zertifikats; `Tools\Sign-HUMigRelease.ps1` signiert die Pruefsummen-Datei (PKCS#7) - ohne Haken Updates wie bisher
- **Automatische Tests auf GitHub** (Windows PowerShell 5.1) bei jedem Push: Syntax + BOM, XAML und alle verwendeten Steuerelemente, Update-Bibliothek, PSScriptAnalyzer, Pester-Tests, Selbsttest; beim Release zusaetzlich Pruefsummen-Datei und Test des kompletten Update-Wegs
- Info-Fenster: Kanal und Pruefung der installierten Version (`Config\installed.json`); Anleitung (F1) passend zur installierten Version
### Hinweis
- Von v2.0.52 und aelter kommt dieses Update einmalig noch ueber den bisherigen Weg (ohne Pruefsumme); danach gilt der eingestellte Kanal

## v2.0.52 - 2026-09-30
### Neu
- Server-Backup **Host-System**: Pruefung, ob VMs Dateien auf C: haben (virtuelle Festplatten = werden mitgesichert, Warnung; nur Konfiguration = Hinweis) - Zeile unter *Host-System mitsichern* (orange, Details im Tooltip), Konsole beim Anhaken, Startabfrage, Zeitplan-Dialog und Protokoll des Laufs
- Server-Backup schreibt jeden Lauf in die **Ereignisanzeige** (Anwendung, Quelle HUMig): ID 1000 OK, 1001 Warnung, 1002 Fehler - auch geplante Laeufe ohne Platte/Profil

## v2.0.51 - 2026-09-30
### Behoben
- Server-Backup *Auswerfen*: warf die Platte auf manchen Servern nicht aus (Explorer-Befehl). Jetzt ueber die Geraeteverwaltung (CM_Request_Device_Eject, zweiter Versuch nach 5 s) mit Grund, falls Windows ablehnt (z. B. Dateien noch geoeffnet), und Angebot, die Platte stattdessen offline zu schalten
- *Nach Sicherung: auswerfen*: drei Versuche im Abstand von 10 s, danach wird die Platte offline geschaltet

## v2.0.50 - 2026-09-30
### Verbessert
- Reiter Restore: Knopf **Im Backup suchen ...** neben *Vergleichen ...* (sucht im markierten Backup)
- Reiter Backup: Knopf **Wichtige Dateien suchen ...** unter *Zusaetzliche Ordner* (Treffer als Zusaetzliche Ordner uebernehmen)
- beide weiterhin auch unter Werkzeuge

## v2.0.49 - 2026-09-30
### Verbessert
- Server-Backup, Bereich *Platten / Verlauf des Profils* uebersichtlicher: je Platte eine Zeile (farbiger Punkt, Bezeichnung, Datum, Alter) getrennt nach *Rotation* und *Archiv*, Markierungen *naechste laut Rotation*, *faellig* / *naechste in ... Tagen*, *letzter Lauf fehlgeschlagen*; Warnungen als farbige Hinweiszeilen; groessere Schrift

## v2.0.48 - 2026-09-30
### Neu
- Server-Backup: **Nach Sicherung** je Platte (Auswahl neben *Auswerfen*, gespeichert im Profil als `DiskAfter`, gilt auch fuer den Zeitplan): *nichts tun*, *auswerfen* (CM_Request_Device_Eject - funktioniert auch ohne Anmeldung als SYSTEM) oder *offline schalten* (Set-Disk -IsOffline); Anzeige in der Zeile unter der Ziel-Platte und in der Startabfrage
- Von HUMig offline geschaltete Platten bleiben beim automatischen Einlesen offline; *Aktualisieren* und der naechste geplante Lauf schalten sie wieder online

## v2.0.47 - 2026-09-30
### Neu
- Server-Backup: **Archiv-Platten** gegen Verschluesselungstrojaner - je Profil Anzahl und Abstand (Profil *Bearbeiten ...*, Standard 30 Tage); Bezeichnung `<Prefix>-A1`, `-A2` ... (Vorschlag in *Platte einrichten*); von der Rotation ausgenommen; rechts im Reiter letzte Archiv-Sicherung und *faellig*-Hinweis; nach einer Archiv-Sicherung Erinnerung zum Auswerfen, Abziehen und getrennten Lagern; Zeitplan nimmt bevorzugt Rotations-Platten; Statistik mit Spalte *Art*
- Anleitung: Abschnitt *Archiv-Platten* mit Faustregel 3-2-1-1-0

## v2.0.46 - 2026-09-30
### Dokumentation
- README, Anleitung und INSTALL ergaenzt: Server-Backup (Vorab-Pruefung auf laufende Sicherung, Zeitplan-Pruefung mit `ConflictWords`, Verlauf pflegen, abgebrochene Laeufe, Rueckfrage beim Schliessen), Treiberverteilung (Pruefung vor der Kopie, Kopie ueber `C$`, Erweiterungs-INFs), pulsierender Punkt, lesbare Dauer, automatische Spaltenbreite

## v2.0.45 - 2026-09-30
### Verbessert
- **Pulsierender gruener Punkt**, solange im Hintergrund gelesen/gearbeitet wird: im Reiter Server-Backup neben dem Ladehinweis (VMs/Laufwerke, Platten, USB-Datentraeger, Versionen, Host-Konfiguration, Platte einrichten) und in der Statusleiste fuer alle Hintergrund-Aufgaben - HUMig wirkt beim Laden nicht mehr eingefroren
- *Zeitplan-Pruefung*: Sanduhr, waehrend die Aufgabenplanung gelesen wird

## v2.0.44 - 2026-09-30
### Verbessert
- Server-Backup: Knopf **Zeitplan-Pruefung** neben *Zeitplan ...* - zeigt alle geplanten Sicherungsaufgaben am Host (fremde Programme, alte Aufgaben, HUMig-Zeitplaene aller Profile) mit Ausloeser, naechstem/letztem Lauf und *Suchwoerter aendern ...*

## v2.0.43 - 2026-09-30
### Neu
- Server-Backup-Zeitplan: **Pruefung auf andere Sicherungsaufgaben** in der ganzen Aufgabenplanung - frei definierbare Suchwoerter (Standard backup, sicherung, wbadmin, veeam, acronis; `-Wort` schliesst aus, Standard -RegIdleBackup) plus Zeitplaene anderer Profile; Ueberschneidung mit dem geplanten Lauf in den naechsten 14 Tagen wird gemeldet (trotzdem planen / nicht planen / Liste); Liste und *Suchwoerter aendern ...* auch ueber Rechtsklick auf *Zeitplan ...*
- **HUMig beenden waehrend einer Server-Sicherung:** Rueckfrage - Sicherung stoppen (wbadmin stop job), im Hintergrund weiterlaufen lassen oder HUMig offen lassen (bisher lief wbadmin nach dem Schliessen unbemerkt weiter)

## v2.0.42 - 2026-09-30
### Behoben
- Server-Backup: ein abgebrochener oder mit Fehler beendeter Lauf (nach Anlegen des Berichtsordners) landet jetzt im Verlauf (Status FEHLER, Hinweis *abgebrochen* bzw. Fehlertext) und bekommt einen Bericht - bisher blieb nur ein Berichtsordner auf der Platte ohne Eintrag

## v2.0.41 - 2026-09-30
### Neu
- Server-Backup: **Vorab-Pruefung auf eine laufende Sicherung/Wiederherstellung** am Host (Get-WBJob, laufende wbadmin-Befehle mit Benutzer und Startzeit) - manueller Start fragt, ob gewartet werden soll; Zeitplan wartet automatisch (hoechstens 8 h, abbrechbar); meldet wbadmin trotzdem "Ein weiterer Sicherungs- oder Wiederherstellungsvorgang wird ausgefuehrt", wartet HUMig und versucht es bis zu zweimal erneut; verstaendlicher Hinweis im Bericht statt nur Exitcode -3
- Server-Backup: **Laeufe aus dem Verlauf entfernen** - Rechtsklick im Verlauf (markierte oder alle fehlgeschlagenen des Profils) bzw. im Fenster *alle Laeufe*; entfernt die Eintraege im Tool-Ordner und auf angesteckten Platten, Sicherung und Berichtsordner bleiben

## v2.0.40 - 2026-09-29
### Verbessert
- Alle Tabellen (Backups, Server-Backup-Verlauf, Ergebnis-/Listenfenster, Geraete (AD), Einstellungen): Spaltenbreite richtet sich nach dem Inhalt - Text wird ganz angezeigt, bei Bedarf waagrechter Bildlauf statt abgeschnittener Spalten

## v2.0.39 - 2026-09-29
### Verbessert
- Dauer ueberall lesbar (z.B. *6 h 12 min*, *3 min 24 s*, *45 s*): Server-Backup (Konsole, Bericht, Verlauf-Spalte *Dauer*, Statistik *Mittlere_Dauer*, alle Laeufe), Backup/Restore (Konsole, Bericht, Manifest, Meldung, geplantes Backup), Software- und Treiberverteilung

## v2.0.38 - 2026-09-29
### Verbessert
- Treiberverteilung: **Vorpruefung vor der Kopie** - PCs ohne passende Hardware, mit derselben aktiven Version (setzt ggf. nur den Schutz) oder mit fremder Geraete-Sperre werden sofort erledigt, ohne das Paket zu kopieren
- Treiberverteilung: Kopie zum Client per Admin-Freigabe (C$) mit Robocopy (mehrere Threads) statt ueber die PowerShell-Sitzung - bei grossen Paketen deutlich schneller; ohne C$-Zugriff wie bisher ueber WinRM

## v2.0.37 - 2026-09-29
### Verbessert
- Treiberverteilung: Erweiterungs-INFs (Klasse Extension/SoftwareComponent, z.B. Audio-Bus-Erweiterung im Intel-Grafikpaket) zaehlen nicht mehr fuer Versionsvergleich, Erzwingen und Schutz - sie werden per pnputil mitinstalliert; Pruefung zeigt sie als *Erweiterung* statt *wuerde installiert*

## v2.0.36 - 2026-09-29
### Verbessert
- Treiberverteilung, Art INF: zum Client werden nur die Unterordner mit INF-Dateien kopiert (z.B. `driver\` statt des ganzen entpackten Pakets mit Setup); Infofeld und Rueckfrage zeigen die Kopiergroesse
- *Am gewaehlten PC pruefen* zeigt nur die passenden Geraete - nur wenn keines passt, zum Vergleich die Geraete derselben Klasse

## v2.0.35 - 2026-09-29
### Verbessert
- Treiberverteilung: wird bei *Ordner hinzufuegen* ein Ordner innerhalb eines Pakets gewaehlt (z.B. entpackter Treiber im Ordner des Setups), kann er als eigenes Paket in den Treiber-Ordner verschoben werden

## v2.0.34 - 2026-09-29
### Verbessert
- Treiberverteilung: *Ordner hinzufuegen* und *Datei hinzufuegen* starten im Treiber-Ordner; ein Ordner bzw. eine EXE/MSI, die schon direkt im Treiber-Ordner liegt, wird nicht nochmals kopiert, sondern als Paket ausgewaehlt

## v2.0.33 - 2026-09-29
### Behoben
- Links (Werkzeuge): Seriennummer (`{SERIAL}`, *Seriennummer in Zwischenablage*) und `{COMPUTER}` kommen jetzt vom **gewaehlten Computer** - remote per PowerShell-Remoting, sonst per WMI (DCOM); nicht lesbar = Hinweis, Link ohne Seriennummer (bisher immer der eigene PC)

## v2.0.32 - 2026-09-29
### Neu
- Treiberverteilung: **Vor Treiber-Updates schuetzen** (je Paket) - nach der Installation setzt HUMig am PC die Richtlinie *Installation von Geraeten verhindern, die diesen Geraete-IDs entsprechen* fuer die Geraete mit diesem Treiber (genaueste Hardware-ID, ohne Retroactive); Windows Update ersetzt den Treiber dann nicht mehr. **Nur Windows Pro, Education und Enterprise** (bei Home wird nichts gesetzt, Hinweis im Ergebnis)
- HUMig hebt eigene Sperren fuer spaetere Installationen automatisch auf und stellt sie bei Fehlern wieder her; fremde Sperren (GPO/Intune) werden gemeldet; ist die Version schon aktiv, wird nur der Schutz gesetzt
- **Sperren am PC ...**: gesperrte Hardware-IDs des gewaehlten Computers mit Geraet, Paket, Version und Herkunft, HUMig-Sperren aufheben; *Am gewaehlten PC pruefen* zeigt Spalte *Gesperrt* und warnt bei nicht unterstuetzter Windows-Edition
### Behoben
- Software-/Treiberverteilung: Anzeige *Gewaehlter Computer* wird beim Aktivieren des Fensters aktualisiert (zeigte den PC beim Oeffnen)

## v2.0.31 - 2026-09-29
### Verbessert
- Software- und Treiberverteilung: *Mehrere PCs ...* oeffnet die PC-Auswahl aus dem Active Directory (anhaken mit OU/Filter, weitere Namen eintragbar, zuletzt gewaehlte PCs vorgehakt) statt eines Textfelds

## v2.0.30 - 2026-09-29
### Neu
- **Treiberverteilung** (Werkzeuge > *Treiber installieren*): eigene Funktion mit eigenem Ordner `Treiberverteilung\` (Einstellungen > Allgemein bzw. je Standort), Paketliste und Verwaltung; Pakete = Ordner mit INF-Dateien und/oder Setup, EXE/MSI, ZIP/CAB werden beim Hinzufuegen entpackt
- Art **INF** per `pnputil /add-driver /subdirs /install` oder **Setup** mit Silent-Parametern; **Treiber erzwingen** installiert eine bestimmte (auch aeltere) Version ueber einen neueren/besser bewerteten Treiber
- INF-Auswertung (Klasse, Anbieter, Version, Datum, Geraete/Hardware-IDs); **Am gewaehlten PC pruefen** zeigt passende Geraete und aktiven Treiber ohne Installation
- Verteilen auf gewaehlten Computer, mehrere PCs oder als Mehrfachaktion *Treiber verteilen* (bis 8 parallel): ueberspringt PCs ohne passende Hardware bzw. mit derselben aktiven Version, Ergebnis mit aktiver Version, Neustart-Hinweis und Log
- Einstellung `DriverFolder` (Allgemein + Standorte)

## v2.0.29 - 2026-09-29
### Neu
- Assistent **Programm hinzufuegen** (Programme > *+ Programm hinzufuegen ...*, auch im Katalog-Editor): installiertes Programm waehlen, HUMig schlaegt Ordner (AppData, Dokumente, ProgramData), Registry-Schluessel (HKCU/HKLM) sowie Plug-ins, Vorlagen, Konfiguration und Lizenzdateien im Programmordner vor - mit Groesse zum Abhaken; Caches/Logs automatisch ausgelassen; Erkennung und Programm-Schliessen automatisch vorbelegt; Speichern oder im Editor verfeinern
### Verbessert
- Katalog-Editor: Knopf *+ Programm hinzufuegen ...* (Assistent), *+ Leer* fuer einen leeren Eintrag; Platzhalter-Umwandlung fuer Profile am Remote-PC ohne lokales Laufwerk

## v2.0.28 - 2026-09-29
### Neu
- Werkzeug **Datenbanken suchen**: lokale Datenbanken (SQLite, Access, KeePass, SQL Server, Firebird) und Datenbank-Dienste am PC finden, je Ordner mit Art, Ort, Groesse, Datum und *Geoeffnet*; uebernehmen als Zusaetzliche Ordner oder als Katalog-Eintrag (Editor vorausgefuellt); auch im Benutzer-Modus
### Verbessert
- Restore: fehlt das Ziel-Laufwerk (z.B. D: am neuen PC), verstaendlicher Hinweis statt Kopierfehler - Daten bleiben im Backup
- Katalog-Editor: Erkennung, die auf jedes Programm passt (z.B. nur ^), wird abgelehnt; *Ordner waehlen* bzw. Uebernahme wandelt auch Pfade eines Remote-PCs in Platzhalter um

## v2.0.27 - 2026-09-29
### Neu
- **Katalog-Editor** (Programme > *Katalog bearbeiten ...*, auch Einstellungen > Module): Eintraege mit Suche/Filter bearbeiten, anlegen, exportieren/importieren; Tests am gewaehlten PC (Erkennung, Paket, Pfad/Registry vorhanden + Groesse, laufende Prozesse, Dienste); *Ordner waehlen* wandelt in Platzhalter um; Anzeige Benutzer/Maschine je Eintrag; Pruefung vor dem Speichern; speichert nur in `Config\apps.json` (Sicherung `apps.json.bak`), Standard-Katalog bleibt unveraendert; Benutzer-Modus nur Ansicht
- Katalog-Felder: `NotTransfer`, `Version`, `CloseProcess`, `StopService`, `Verified` (Datum, Quellen, Notiz), je Eintrag `Role` und `DbKind` (abwaertskompatibel)
- **Programm vorher schliessen:** laeuft ein Programm, fragt HUMig vor Backup/Restore einmal fuer alle: schliessen, schliessen (notfalls beenden), ueberspringen oder trotzdem kopieren - auch remote (Schliessen in der Sitzung des Benutzers); geplante Backups beenden nie ein Programm, das Modul wird uebersprungen und gemeldet; Vorab-Pruefung zeigt laufende Programme
- **Dienste stoppen** fuer Dienst-Datenbanken (nur als Administrator), danach immer wieder starten (auch bei Fehler/Abbruch)
- Datenbanken: SQLite-Begleitdateien (-wal/-shm/-journal) werden mitkopiert, Warnung bei geoeffneter Access-Datenbank (.laccdb/.ldb)
- Uebersicht *Programme*: Spalten Nicht uebertragbar, DB, Schliessen, Geprueft; Checkliste nach dem Restore mit nicht Uebertragbarem, Versionshinweis und Datenbank-Hinweisen
### Verbessert
- Robocopy-Fehler nennen die betroffenen (z.B. gesperrten) Dateien in Protokoll und Bericht; fehlgeschlagene Dateien machen den Eintrag mindestens zur Warnung
- Manifest/Bericht halten je Modul fest, ob ein Programm geschlossen/uebersprungen/trotzdem kopiert und ob Dienste gestoppt wurden

## v2.0.26 - 2026-09-28
### Verbessert
- Zeitplan-Verwaltung (Rechtsklick auf *Zeitplan ...*): neue Spalte **Was** - gesicherte Module, Zusaetzliche Ordner mit Pfad

## v2.0.25 - 2026-09-28
### Behoben
- *Groesse ermitteln* / *Vorab-Pruefung*: mit genau einem angehakten Modul (z.B. nur Zusaetzliche Ordner) kam "Keine Module gewaehlt" und keine Groesse

## v2.0.24 - 2026-09-28
### Neu
- Backup: **Zeitplan** - eigenes Profil automatisch sichern (taeglich, woechentlich oder bei Anmeldung), fortlaufend oder als neues Backup, auf USB-Laufwerk (Erkennung ueber die Bezeichnung) oder Netzlaufwerk (UNC); geplante Aufgabe im Konto des Benutzers ohne Kennwort, auch im Benutzer-Modus; HUMig muss nicht geoeffnet sein
- Zeitplan: optional alte Backups automatisch loeschen (neueste N bleiben, Standard aus), Windows-Meldung mit Link zum Bericht, Verwaltung per Rechtsklick (jetzt starten, Protokoll, Bericht, loeschen)
### Behoben
- Nur Zusaetzliche Ordner sichern/messen: war das Modul nach *Keine* oder einem Vorlagenwechsel nicht mehr angehakt, kam "Keine Module gewaehlt" und keine Groesse - sind Ordner eingetragen, bleibt das Modul jetzt angehakt

## v2.0.23 - 2026-09-28
### Doku
- USMT: klargestellt, dass USMT auch fuer den Restore auf einen **neuen PC ohne Profil** noetig ist (LoadState legt das Profil an); ohne USMT muss sich der Benutzer vorher einmal anmelden (INSTALL.md, BIN\LIESMICH.txt, Anleitung)

## v2.0.22 - 2026-09-28
### Neu
- Server-Backup: **Laufwerke dieses Servers** sichern (Volume-Sicherung per wbadmin -include, blockbasiert) - auch auf Servern **ohne Hyper-V**; mit Pruefung, Verlauf, Bericht und Zeitplan
- Server-Backup: Reiter auf jedem Windows Server sichtbar; ohne Hyper-V verstaendlicher Hinweis statt WMI-Fehler ("kein Hyper-V - VMs am Hyper-V-Host sichern")
### Verbessert
- Host-Konfiguration auf Servern ohne Hyper-V: nur Netzwerk/IP, keine Hyper-V-Fehlermeldungen
- Zeitplan speichert die Auswahl exakt (VMs und Laufwerke); aeltere Zeitplaene laufen unveraendert

## v2.0.21 - 2026-09-28
### Verbessert
- Server-Backup: **neuer Bericht** (Bericht.html) - deutsch, Status mit erklaerendem Satz, Hinweise mit "Was tun", alle Dateien des Laufs als Links mit Erklaerung, komplettes Protokoll des Laufs (aufklappbar), Hinweis zur Wiederherstellung
- Server-Backup: Status **OK (Hinweis)** - vollstaendig gesichert, aber mit Hinweis (z.B. VM offline gesichert); **Warnung** nur noch, wenn wirklich etwas nicht einwandfrei ist (Pruefung, Host-Konfiguration, Host-System)

## v2.0.20 - 2026-09-28
### Neu
- Server-Backup: Grund fuer eine **Offline-Sicherung** wird aus dem Hyper-V-Protokoll gelesen und in Konsole, Bericht und Verlauf genannt (z.B. "dynamische Datentraeger im Gast") inkl. Abhilfe
- Server-Backup: Verlauf mit Spalte **Hinweis** (warum Warnung/Fehler); **Doppelklick** auf einen Lauf oeffnet dessen Bericht
- Server-Backup: VMs, die nur offline sicherbar sind, werden in der VM-Liste orange markiert und **vor dem Start** gemeldet (auch im Protokoll geplanter Laeufe)

## v2.0.19 - 2026-09-28
### Neu
- Server-Backup: **Zeitplan** - einmalig, taeglich oder woechentlich als geplante Aufgabe (Aufgabenplanung \HUMig, laeuft als SYSTEM ohne Anmeldung) mit den angehakten VMs; Uebersicht mit naechstem/letztem Lauf, Jetzt starten, Loeschen; Protokoll `Logs\ServerBackup\Aufgabe_*.log`
### Verbessert
- Server-Backup: nach dem Umbenennen einer Platte werden ihre bisherigen Verlaufseintraege automatisch dem neuen Namen zugeordnet (Platte und Tool-Ordner)

## v2.0.18 - 2026-09-28
### Neu
- Server-Backup: **Profil bearbeiten** - Name frei aenderbar (Verlauf im Tool-Ordner und auf angesteckten Platten wird uebernommen, spaeter angesteckte Platten werden automatisch zugeordnet), Platten-Bezeichnung, Anzahl Platten, Warnfrist
- Server-Backup: Profil wird bei jeder Sicherung auch auf der Platte gespeichert (`profiles.json`) und kann an einem anderen/neu installierten Host von der Platte uebernommen werden
### Behoben
- Platte einrichten: Partitionsstil wurde auf manchen Servern als Zahl geliefert (Anzeige "2", eine neue leere Platte waere nicht initialisiert worden)
- Statusleiste zeigt die aktuelle Phase (Schattenkopie) statt "Host-Konfiguration"
### Geaendert
- Hinweis zu VMs mit Pruefpunkten sachlich korrigiert (Einschraenkung laut KB 958662 nur fuer Server 2008 belegt)

## v2.0.17 - 2026-09-28
### Neu
- Reiter **Server-Backup** (Hyper-V-Host, als Administrator): VMs je Profil (Schule/Standort) mit der Windows Server-Sicherung online auf rotierende USB-Platten sichern
  - Profile mit VM-Auswahl, Platten-Bezeichnung und Anzahl Platten; Platte des Profils wird an der Bezeichnung erkannt, fremde Platten werden nachgefragt
  - **Platte einrichten**: nur USB-Platten (nie System-/Startplatten oder Platten mit VM-Dateien), GPT, NTFS 64K, Bestaetigung per Datentraegernummer
  - Pruefung nach der Sicherung (Version, enthaltene VMs), Warnung bei Offline-Sicherung und VMs mit mehreren Pruefpunkten
  - **Host-Konfiguration**: Switches, SET-Teams, Host-vNICs/VLANs, IP, Netzwerkkarten, VM-Einstellungen als HTML/JSON und Skript `Restore-VMSwitches.ps1`
  - Option **Host-System** (Bare-Metal, `-allCritical`)
  - Verlauf auf der Platte und im Tool-Ordner, Rotationsempfehlung, **Statistik / Uebersicht** ueber alle Profile und Platten, Versionen der Platte, Auswerfen, Hilfe zum Wiederherstellen
  - Windows Server-Sicherung direkt aus dem Reiter installierbar

## v2.0.16 - 2026-09-27
### Verbessert
- USMT: Protokoll nennt die USMT-Version; bekannte Startfehler werden erklaert (z.B. Code -1073741511 = USMT-Version passt nicht zum Windows des PCs, DLL fehlt, falsche Architektur)
- Gruppenrichtlinien-Ergebnis: ohne Benutzer-Teil steht die echte gpresult-Meldung im Hinweis statt einer Vermutung

## v2.0.15 - 2026-09-27
### Verbessert
- Gruppenrichtlinien-Bericht (remote): angewendete GPOs zuerst, Anzahl je Teil, nicht lesbare GPOs (nur GUID) mit verstaendlichem Grund; keine '?' mehr im Datum

## v2.0.14 - 2026-09-27
### Behoben
- Gruppenrichtlinien-Ergebnis remote: `gpresult /h` ist in Remote-Sitzungen nicht erlaubt (*Zugriff verweigert*, auch als SYSTEM). Das Tool erstellt jetzt einen eigenen HTML-Bericht aus `gpresult /x` und `/v`: angewendete und nicht angewendete GPOs mit Grund (deaktiviert, WMI-Filter, Sicherheitsfilter), Sicherheitsgruppen und alle Einstellungen als Text. Lokal bleibt der Original-Bericht

## v2.0.13 - 2026-09-27
### Behoben
- Gruppenrichtlinien-Ergebnis: `gpresult /s` scheiterte mit *Zugriff verweigert* - gpresult laeuft jetzt am Ziel-PC als kurzzeitige geplante Aufgabe unter SYSTEM (kein leerer Bericht, keine DCOM-Rechte noetig); der Hinweis nennt den echten Grund, wenn der Benutzer-Teil fehlt

## v2.0.12 - 2026-09-27
### Behoben
- **Gruppenrichtlinien-Ergebnis remote** lieferte einen leeren Bericht (gpresult in einer WinRM-Sitzung): jetzt `gpresult /s <PC>` von diesem PC aus (RSoP ueber WMI). Hat der gewaehlte Benutzer am Ziel-PC keine Richtlinien-Daten (nie angemeldet), kommt automatisch der Computer-Teil mit Hinweis

## v2.0.11 - 2026-09-27
### Neu
- Werkzeug **Laufwerke (C$)**: links C: des gewaehlten PCs im Explorer (remote `\\PC\C$`), rechts Auswahl aller Laufwerke (USB-Sticks hervorgehoben, mit Name und freiem Platz) und Freigaben des PCs

## v2.0.10 - 2026-09-27
### Verbessert
- Benutzerliste: Dienstkonten (NT SERVICE, SQL, IIS ...) werden nicht mehr angezeigt
- *[angemeldet]* nur noch bei echter Desktop-Sitzung; nur geladene Registry (z.B. getrennte Sitzung) erscheint als *[aktiv]*
- *Alte Profile loeschen* zeigt keine Dienstkonten-Profile mehr an (Schutz vor versehentlichem Loeschen)
- Vorauswahl: am eigenen PC/Server der Benutzer, der HUMig startet - nicht mehr der erste mit geladener Registry

## v2.0.9 - 2026-09-27
### Behoben
- **Backup loeschen**: Backups mit sehr langen Pfaden (ueber 260 Zeichen) oder schreibgeschuetzten Dateien liessen sich nicht loeschen (*keine Loeschberechtigung*). Pruefung und Loeschen laufen jetzt ueber Windows-Funktionen mit Langpfad-Unterstuetzung; die Meldung nennt den Grund je Datei (Zugriff verweigert / Datei geoeffnet)

## v2.0.8 - 2026-09-27
### Behoben
- **Desktop-Symbolanordnung** wurde beim Restore nicht uebernommen (Windows schreibt die Positionen erst beim Abmelden in die Registry): die Positionen werden jetzt direkt vom laufenden Desktop gelesen (`positions.tsv`, wie ReIcon in der Vorgaengerversion) und nach dem Explorer-Neustart wieder gesetzt - auch bei der ersten Anmeldung des Benutzers am neuen PC. Backups der Vorgaengerversion (`ICONS\IconLayouts.ini`) werden ebenfalls zurueckgespielt
- Voraussetzung beim Backup: Benutzer ist angemeldet (sonst nur Registry-Anordnung); *Symbole automatisch anordnen* muss aus sein

## v2.0.7 - 2026-09-27
### Verbessert
- Info: Link zur Projektseite und Lizenz-Hinweis sind anklickbar

## v2.0.6 - 2026-09-27
### Behoben
- Anleitung im Benutzer-Modus: *Datei kann nicht erstellt werden* - die Anleitung wird jetzt ueberschrieben statt verschoben und landet, wenn der Tool-Ordner dem Benutzer nicht gehoert, im eigenen LocalAppData

## v2.0.5 - 2026-09-27
### Behoben
- **Backup loeschen ganz oder gar nicht**: vorher wird fuer jede Datei geprueft, ob sie geloescht werden darf (Berechtigung, nicht geoeffnet) - sonst wird nichts geloescht (vorher blieb bei *Zugriff verweigert* ein halb geloeschtes Backup zurueck). Gilt auch fuer *Alte loeschen*
- Benutzer-Modus: Knopf *Loeschen* ausgeblendet (Backups loescht der Administrator)

## v2.0.4 - 2026-09-27
### Behoben
- **Backup/Restore mit genau einem Modul** meldete *Keine Module gewaehlt* (PowerShell 5.1 kennt `.Count` bei einem einzelnen Objekt nicht) - betraf Admin- und Benutzer-Modus
### Geaendert
- Vorlagen allgemein benannt: *Lehrer-Notebook* -> **Notebook**, *Verwaltungs-PC* -> **Buero-PC (mit Druckertreibern)**, *Schueler-Geraet* -> **Minimal** (Inhalt unveraendert, zuletzt gewaehlte Vorlage wird uebernommen)
- Anleitung: Vorlagen als Tabelle erklaert

## v2.0.3 - 2026-09-27
### Behoben
- Benutzer-Modus: *Backup starten* meldete trotz Haekchen *Keine Module gewaehlt* - Modulauswahl robuster (Sperre nur noch im Reiter Restore beruecksichtigt), bei leerer Auswahl Diagnose in der Konsole
- Benutzer-Modus: Computer- und Benutzerfeld bleiben nach einem Backup/Restore gesperrt

## v2.0.2 - 2026-09-27
### Neu
- **Benutzer-Modus** (ohne Administratorrechte): Start ueber **HUMig-Benutzer.exe** / **Start-Benutzer.cmd** oder *Nein* bei der Admin-Abfrage. Fest dieser PC und der angemeldete Benutzer; nur Module des eigenen Profils (+ Zusaetzliche Ordner); Eintraege in Programme/Windows/HKLM werden beim Restore uebersprungen; Drucker/Explorer-Aktionen laufen sofort in der Sitzung; Backup-Liste zeigt nur eigene Backups; Werkzeuge: *Im Backup suchen*, *Wichtige Dateien suchen*, Anmeldedaten, Profilordner. Einstellungen, Update und Systemfunktionen sind ausgeblendet, gemeinsame Vorgaben werden nicht veraendert
- Anleitung: Kapitel *Benutzer-Modus*
### Verbessert
- README mit Uebersicht und Badges

## v2.0.1 - 2026-09-27
### Behoben
- Anleitung: Browser meldete *Zugriff auf die Datei nicht moeglich* - die Anleitung wird jetzt direkt als `Docs\Anleitung.html` im Tool-Ordner aktualisiert (sonst unter *Oeffentliche Dokumente*) und ueber den Explorer im Kontext des angemeldeten Benutzers geoeffnet

## v2.0.0 - 2026-09-27
Erste Veroeffentlichung von HUMig v2 (Neuentwicklung fuer Windows 10/11):
- Backup/Restore von Benutzerprofilen lokal oder ueber das Netzwerk (Robocopy, Registry-Export, optional USMT), inkrementell, mit Vorab-Pruefung, Pruefung danach und Pruefsummen-Katalog
- Cloud-Ordner aller Anbieter werden erkannt, Nur-Cloud-Dateien nie heruntergeladen
- Programm-Katalog mit Einstellungen und Lizenzdateien, Nachinstallation aus der Softwareverteilung
- Restore-Vorschau, Checkliste, Backup-Vergleich, HTML-Uebersicht, Aufbewahrungsregeln
- Werkzeuge: Fernwartung, AD-Mehrfachaktionen, Inventar, Autopilot-Hash, BitLocker, Profil-Reparatur, Diagnose, Softwareverteilung
- Standorte, Anzeige-Skalierung, Update ueber GitHub, Anleitung (F1)
