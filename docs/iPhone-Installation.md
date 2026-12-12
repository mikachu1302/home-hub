# Home Hub auf dem iPhone installieren

Anleitung für ein iPhone (zum Beispiel das iPhone 13 mini) mit einem MacBook oder einem Windows-PC (siehe „Statt des MacBooks: ein Windows-PC“). Es kostet nichts.
Stand: 12. Dezember 2026, nach der AltStore-Dokumentation (Links ganz unten). Übernommen aus der Anleitung von TV Remote.

## Worum es geht

Die App liegt nicht im App Store. Du bekommst sie als Datei (`HomeHub-unsigned.ipa`) und installierst sie mit
**AltStore**. Das Programm trägt deine Apple-ID in die App ein, damit das iPhone sie öffnen darf.

Die Sache hat einen Haken, und der kommt von Apple, nicht von der App: Mit einer kostenlosen Apple-ID **läuft eine
selbst installierte App nach 7 Tagen ab** und lässt sich dann nicht mehr öffnen. Sie muss einmal pro Woche
„aufgefrischt" werden. Das erledigt AltStore von selbst, wenn das MacBook an und im selben WLAN ist (Schritt 6).
Der Rest der Zeit läuft die App ganz ohne MacBook. Deine Einstellungen und die Kopplung mit dem Fernseher bleiben
beim Auffrischen erhalten.

**Home Hub ersetzt TV Remote:** die Fernbedienung für den Stick ist in Home Hub enthalten (Seite „Android TV“). Wer
TV Remote schon installiert hat, kann es in AltStore löschen, sobald Home Hub läuft; Home Hub koppelt sich selbst
neu mit dem Stick.

## Das brauchst du

- iPhone mit **iOS 16 oder neuer** (Einstellungen → Allgemein → Info → iOS-Version)
- MacBook mit **macOS 11 oder neuer** (oder ein Windows-PC, siehe unten)
- das Kabel zwischen iPhone und MacBook (nur für die Einrichtung)
- eine Apple-ID. Am sichersten ist eine **zusätzliche, nur dafür angelegte Apple-ID** (kostenlos auf appleid.apple.com).
  Die Zugangsdaten gehen nur an Apple, trotzdem muss deine Haupt-ID nicht dabei sein.
- WLAN, in dem iPhone und MacBook beide sind (kein Gäste- oder Firmen-WLAN)

## Schritt 1: AltServer auf dem MacBook installieren (einmalig)

1. Auf dem MacBook **altstore.io** öffnen und „AltServer für macOS" laden.
2. Die Datei entpacken und `AltServer.app` in den Ordner **Programme** ziehen.
3. AltServer starten. Danach erscheint ein kleines Symbol oben in der Menüleiste.
4. Wenn macOS nach Benachrichtigungen fragt: erlauben (sonst siehst du nicht, ob die Installation geklappt hat).

## Schritt 2: AltStore auf das iPhone bringen (einmalig)

1. iPhone per Kabel mit dem MacBook verbinden, **entsperren** und auf dem iPhone „Diesem Computer vertrauen" antippen.
2. Auf dem MacBook den **Finder** öffnen, links das iPhone anklicken und die Option
   **„Dieses iPhone anzeigen, wenn es mit dem WLAN verbunden ist"** einschalten (Haken setzen, „Anwenden"; bei AltStore
   heißt die Option „Show this iPhone when on WiFi", der deutsche Wortlaut kann leicht abweichen). Das braucht AltStore,
   um sich später über das WLAN aufzufrischen.
3. In der Menüleiste auf das **AltServer-Symbol** klicken → **„Install AltStore"** → dein iPhone auswählen.
4. Die Apple-ID und das Passwort eingeben (und den Code, falls Apple einen schickt). Beides geht nur an Apple.
   Kommt ein Hinweis „Mail-Plug-in installieren", die Schritte aus dem Hinweis befolgen.
5. Warten, bis eine Meldung „Installation Succeeded" erscheint. Wenn AltStore danach nicht auf dem Home-Bildschirm
   auftaucht: iPhone einmal neu starten.

## Schritt 3: AltStore auf dem iPhone erlauben (einmalig)

1. **Einstellungen → Allgemein → VPN & Geräteverwaltung** → auf deine Apple-ID tippen → **„Vertrauen"** → bestätigen.
2. **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus** → einschalten. Das iPhone startet neu; nach dem Neustart
   erscheint eine Frage, die du mit **„Einschalten"** und deinem Code bestätigst.
   (Der Schalter taucht meist erst auf, nachdem AltStore installiert ist. Fehlt er, Schritt 2 wiederholen.)

## Schritt 4: die App laden und installieren

1. Die Datei `HomeHub-unsigned.ipa` kommt als Release auf GitHub (`https://github.com/mikachu1302/home-hub/releases`)
   oder direkt per Nachricht. Solange ein Release noch ein **Entwurf** ist, sieht man es nur, wenn man bei GitHub als
   Besitzer angemeldet ist. Am einfachsten: auf dem **MacBook** im Browser (angemeldet) laden und per **AirDrop** ans
   iPhone schicken, oder direkt auf dem **iPhone** in Safari öffnen und „Laden“ wählen. Die Datei liegt
   danach in der App **Dateien** im Ordner **Downloads**.
2. **AltStore** öffnen → unten **„My Apps"** → oben links auf das **„+"** → die Datei `HomeHub-unsigned.ipa`
   auswählen → bei Nachfrage mit der Apple-ID anmelden.
3. Warten. Wenn **Home Hub** in der Liste „My Apps" steht und auf dem Home-Bildschirm erscheint, ist sie installiert.

## Schritt 5: erster Start und Einrichtung

1. **Home Hub** öffnen. Beim ersten Gerät im Netz fragt das iPhone, ob die App **Geräte im lokalen Netzwerk finden**
   darf: **„Erlauben"**. (Ohne das findet und erreicht sie nichts. Falls du „Nicht erlauben" getippt hast:
   Einstellungen → Home Hub → „Lokales Netzwerk" einschalten.)
2. **Einrichtung vom anderen Handy übernehmen** (der einfachste Weg): Auf dem Android-Handy in Home Hub
   **Settings → Share → Show QR code**. Den Code mit der **Kamera-App** des iPhones scannen und den Link öffnen. Home Hub
   fragt „Import setup?“ und zeigt, was übernommen wird: **„Import"**. Danach sind Schalter, Räume, die IR Bridge, der
   Fernseher und die eigenen Seiten da. Das Passwort der IR Bridge kommt nur mit, wenn auf dem Android-Handy
   „IR Bridge password“ angehakt war.
   Alternativ: auf dem anderen Handy „Copy link“, den Link ans iPhone schicken, kopieren und in Home Hub
   **Settings → Share → Paste link** antippen.
3. **Den Stick koppeln** (das geht nicht über den QR-Code, jedes Handy koppelt sich selbst): Seite **„Android TV"** →
   **„Find TVs"** → auf den Stick tippen → den **Code mit 6 Zeichen** vom Fernseher eingeben → **„Pair"**.
4. **Den Hisense-Fernseher einrichten** (Seite „TV“; auch das geht nicht über den QR-Code, nur die Adresse des Fernsehers
   kommt mit der Einrichtung mit):
   1. Die **Zertifikatsdatei von Hisense** (PEM, mit Zertifikat und Schlüssel in einer Datei oder in zwei) aufs iPhone
      bringen, zum Beispiel per AirDrop oder in die Dateien-App. Sie gehört Hisense, liegt nicht im Repository, nicht in der
      App und wird nie geteilt.
   2. In Home Hub **Settings → TV**, Abschnitt **„Remote control“** → bei „Certificate“ auf **„Import“** → die Datei(en)
      auswählen. Bei zwei Dateien beide zusammen auswählen. Danach steht dort eine Zeile mit dem Zertifikat und seiner Gültigkeit statt „Not imported“;
      es liegt verschlüsselt im Schlüsselbund des iPhones.
   3. Auf die Seite **„TV“** gehen und **„Pair with the TV“** antippen (oder in Settings → TV bei „Pairing“ auf „Pair“).
   4. Der Fernseher zeigt für **ein paar Sekunden einen 4-stelligen Code**. Sofort eingeben; sobald die vierte Ziffer drin
      ist, wird er gesendet. War der Code falsch oder zu spät, kommt ein neuer.
   5. Danach zeigt die Seite die Fernbedienung, und im Menü steht der Zustand des Fernsehers („On · …“ oder „Standby“).
      Diese Seite schaltet **echte** Geräte: Fernseher an/aus, Eingänge und Lautstärke wirken sofort.
5. Fertig. Zurück zum Menü geht es mit der kleinen Pfeiltaste oben links oder durch Wischen vom linken Rand.

Die App ist auf Englisch.

## Schritt 6: jede Woche auffrischen

Die App läuft 7 Tage ab der Installation oder dem letzten Auffrischen. Damit sie nicht abläuft:

- **MacBook einschalten**, AltServer läuft (Symbol in der Menüleiste), iPhone und MacBook im **selben WLAN**. (Mit einem Windows-PC: AltServer läuft, Symbol in der Taskleiste.)
- In **AltStore** am iPhone **„My Apps" → „Refresh All"** antippen. Ist in AltStore (Reiter „Settings") **„Background
  Refresh"** eingeschaltet, wacht AltStore von Zeit zu Zeit von selbst auf und frischt die Apps auf, sobald das MacBook
  erreichbar ist. Dafür muss auch die iOS-Hintergrundaktualisierung für AltStore an sein (Einstellungen → Allgemein →
  Hintergrundaktualisierung).
- Ist die App trotzdem abgelaufen: Sie lässt sich nicht mehr öffnen. Dann einfach auffrischen wie oben. Normalerweise
  sind Einstellungen und Kopplung danach noch da; falls nicht, die Einrichtung neu übernehmen und neu koppeln (Schritt 5).

Eine neue Version der App installierst du genauso wie in Schritt 4: die neue Datei laden und über „+" installieren. Sie
ersetzt die alte; Einstellungen und Kopplung bleiben normalerweise erhalten.

## Statt des MacBooks: ein Windows-PC

Ein Windows-PC, der zu Hause im selben WLAN ist und ohnehin immer läuft, kann die Aufgabe des MacBooks übernehmen: Er
signiert die App einmal pro Woche neu. AltServer für Windows gibt es von AltStore selbst. Laut den Versionshinweisen
unterstützt es seit **Version 1.8 (September 2026) auch ARM-Prozessoren** (zum Beispiel Snapdragon). Auf einem ARM-PC
ist es für Home Hub noch **nicht ausprobiert**.

Einmalig am PC (nach der AltStore-Anleitung für Windows, Links unten):

1. **iTunes** aus dem Microsoft Store installieren. iCloud ist laut der aktuellen Anleitung nicht mehr nötig. Klappt die
   Anmeldung später nicht, hilft laut AltStore-Fehlersuche, iTunes und iCloud stattdessen direkt von apple.com zu
   installieren (nicht aus dem Store) und die Store-Versionen zu löschen.
2. **AltServer für Windows** von altstore.io laden (`AltInstaller.zip`), entpacken und `Setup.exe` ausführen.
3. AltServer **als Administrator** starten (Windows-Suche „AltServer“ → „Als Administrator ausführen“). Fragt Windows
   nach dem Zugriff auf **private Netzwerke**: erlauben. AltServer erscheint als Symbol in der Taskleiste (unten rechts).
4. Das iPhone **per Kabel** anschließen, entsperren und „Diesem Computer vertrauen“ antippen. In **iTunes** mit der
   Apple-ID anmelden und für das iPhone **„Mit diesem iPhone über WLAN synchronisieren“** einschalten („Wi-Fi sync“,
   danach „Anwenden“). Ohne das findet AltServer das iPhone später nicht über das WLAN.
5. Auf das **AltServer-Symbol** in der Taskleiste klicken → **„Install AltStore“** → das iPhone wählen → mit **derselben
   Apple-ID wie bisher** anmelden (Zugangsdaten gehen nur an Apple). Wenn die Meldung „Installation Succeeded“ kommt,
   fertig; das iPhone danach einmal neu starten, falls AltStore nicht auftaucht.
6. Auf dem iPhone prüfen, wie in Schritt 3: **Vertrauen** unter VPN & Geräteverwaltung und der **Entwicklermodus**.

Danach genau wie beim MacBook (Schritt 4 bis 6): neue Versionen über „+“ in AltStore installieren, einmal pro Woche
auffrischen. Der PC muss dafür an sein, AltServer laufen (nach einem Neustart des PCs AltServer wieder als Administrator
starten; ein Autostart ist nicht ausprobiert) und beide Geräte im selben WLAN sein.

**Wechsel vom MacBook auf den PC:** AltServer legt pro Computer ein eigenes Signierzertifikat an und ersetzt dabei ein
älteres derselben Apple-ID. Apps, die mit dem alten Zertifikat signiert wurden, lassen sich danach unter Umständen erst
wieder öffnen, nachdem der neue AltServer sie aufgefrischt hat („My Apps“ → „Refresh All“). Die Daten bleiben dabei
normalerweise erhalten, **geprüft ist das hier nicht**. Deshalb:
- den Wechsel gleich **nach einem erfolgreichen Auffrischen** machen, nicht kurz vor Ablauf der 7 Tage,
- dieselbe Apple-ID benutzen (mit einer anderen wäre es eine zweite, getrennte Installation ohne die Daten),
- die App **nicht löschen**, auch wenn sie sich kurz nicht öffnen lässt, sondern in AltStore auffrischen (lässt sich
  AltStore selbst nicht öffnen: im AltServer des PCs „Install AltStore“ noch einmal wählen),
- das neue Home Hub erst installieren, wenn der Wechsel geklappt hat.

Fehlersuche am PC: Windows-Firewall (private Netzwerke erlaubt?), „Wi-Fi sync“ in iTunes an, AltServer als
Administrator gestartet, Datum und Uhrzeit des PCs stimmen, AltServer auf dem neuesten Stand (die Versionshinweise nennen
Windows-Korrekturen zu Fehler -22410 und zu wiederholten Zwei-Faktor-Abfragen).

## Grenzen der kostenlosen Apple-ID

- Höchstens **3 selbst installierte Apps** gleichzeitig. Wenn es voll ist, lässt sich in AltStore eine App deaktivieren
  (ihre Daten werden gesichert, der Platz wird frei).
- Es sind höchstens **10 „App-IDs"** gleichzeitig möglich; jede läuft nach einer Woche aus. Wird das knapp, einfach ein paar
  Tage warten.

## Wenn etwas nicht klappt

- **AltStore findet AltServer nicht / „Could not find AltServer":** MacBook muss an sein, AltServer laufen, beide Geräte im
  selben WLAN (kein Gäste- oder Firmen-WLAN). Hilft alles nichts: iPhone per Kabel anschließen und es nochmal versuchen.
- **Die Anmeldung mit der Apple-ID hängt oder schlägt fehl:** nochmal versuchen, Zugang auf appleid.apple.com prüfen oder
  eine neue, nur dafür angelegte Apple-ID verwenden.
- **App lässt sich nicht öffnen („Nicht vertrauenswürdiger Entwickler" oder „Entwicklermodus"):** Schritt 3 prüfen.
- **„Can't reach the TV, retrying" oder „Can't reach the devices":** Gerät an? Gleiches WLAN (oder unterwegs das VPN an)?
  „Lokales Netzwerk" für Home Hub erlaubt? Tippen auf die Statuszeile bzw. „Try now" versucht es sofort neu.
- **Pairing schlägt fehl:** dem Fernseher einen Moment geben und nochmal. Der Fernseher zeigt dann einen neuen Code.
- **Seite „TV“ sagt „Certificate missing“:** Settings → TV → „Remote control“ → „Import“ (Schritt 5.4). **„Not paired yet“:**
  „Pair with the TV“. **„Pair again“ / „TV certificate changed“:** die Kopplung ist abgelaufen oder der Fernseher hat ein neues
  Zertifikat; einfach nochmal koppeln.
- **Android TV: „⚠ Pair again“ im Menü:** der Stick kennt dieses iPhone nicht mehr (zum Beispiel weil man ein anderes Handy
  gekoppelt hat). Settings → Android TV → „Add a TV…“ → den Stick antippen und den Code eingeben, den der Fernseher zeigt.
  Das iPhone meldet sich jetzt mit einem eigenen Namen („Home Hub“ und vier Zeichen), damit der Stick mehrere Handys
  auseinanderhält.
- **Zertifikat wird abgelehnt:** die Datei muss genau ein Zertifikat und einen privaten Schlüssel enthalten (PEM, mit den
  Zeilen `-----BEGIN …-----`). Der Hinweis in der App sagt, was fehlt.

**Wichtig:** Die iPhone-App ist neu. Sie wurde in einer Testumgebung mit nachgebauten Geräten geprüft, aber noch nicht
an einem echten iPhone mit den echten Schaltern, der IR Bridge und dem Stick. Wenn irgendwo eine Fehlermeldung erscheint, bitte ein Foto oder den Text
der Meldung schicken, dann lässt sich das schnell beheben.

## Quellen

- AltStore, Installation unter macOS: https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos
- AltStore, Installation unter Windows: https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows
- AltStore, Grundlagen, Auffrischen und Grenzen: https://faq.altstore.io/altstore-classic/your-altstore
- AltStore, App-IDs: https://faq.altstore.io/altstore-classic/app-ids
- AltStore, Fehlersuche: https://faq.altstore.io/altstore-classic/troubleshooting-guide
- AltServer, Versionshinweise: https://faq.altstore.io/release-notes/altserver
