# Sicherheit der Ordner-Synchronisation

Bedrohungsmodell: Ein Angreifer mit Schreibrecht im lokal überwachten Ordner des Nutzers
(Dateien, Verknüpfungen und Unterordner austauschen).

Abgedeckt:

- Hochgeladen wird eine private Kopie, die aus EINEM Lesevorgang über ein geprüftes Handle
  entsteht (POSIX `O_NOFOLLOW`, Windows `GetFinalPathNameByHandle`); Prüfsumme und Inhalt sind identisch.
- Nur reguläre Dateien innerhalb des aufgelösten Ordners; Verknüpfungen werden nie verfolgt.
- «Erledigt»: Quelle wird aufgelöst, muss im aufgelösten Ordner liegen, Grösse und Zeit werden
  unmittelbar vor dem Umbenennen geprüft; Ziel muss im Ordner liegen.
- Papierkorb: Die Datei wird zuerst in einen frisch angelegten, zufällig benannten privaten Ordner
  (0700, Besitzer geprüft; Windows: ACL nur für den Benutzer) auf demselben Laufwerk verschoben,
  dort erneut geprüft und direkt vor dem Aufruf nochmals; nur dieser Pfad geht an den Papierkorb.
  Es wird nie endgültig gelöscht; bei Abweichungen bleibt die Datei in Quarantäne und der Pfad
  steht in der Meldung.
- Der Basisordner `.juro-paperless-intern` ist 0700, gehört dem Benutzer und ist ein echtes Verzeichnis.
  Gehört ein Ordner auf dem Weg vom überwachten Ordner bis zum Elternordner der Datei (und der bestehende
  Teil des Ziels «Erledigt/…») jemand anderem (ausser root), ist eine Verknüpfung oder für Gruppe/andere
  beschreibbar (auch mit Sticky-Bit), gibt es KEINE Aktion danach (weder Papierkorb noch «Erledigt»): Die Datei bleibt
  liegen, nie Rückfall auf «Erledigt» (`AktionVerboten`, Prüfung in `verschieben()` selbst), die App zeigt einen Hinweis; Hochladen geht weiter. Windows: ACL-Prüfung nicht umgesetzt.
- Weicht die Datei nach dem Verschieben ab, bleibt sie in Quarantäne; der Pfad steht in der Meldung.
- Aktionen laufen nur nach serverseitiger Bestätigung des Dokuments; Kontowechsel verwerfen die Warteschlange.
- Papierkorb-Aufrufe übergeben Pfade nur als Argument bzw. Umgebungsvariable, nie im Skripttext.

Nicht abgedeckt (Restrisiko):

- Descriptor-basierte Operationen (`openat`/`renameat`/`unlinkat` mit `O_NOFOLLOW`-Verzeichnisdeskriptoren,
  Windows-Handle-Rename) fehlen bewusst; die Ordnerprüfung oben (Besitzer, nicht beschreibbar für andere)
  ersetzt sie für das Bedrohungsmodell «Angreifer im eigenen Ordner».

- Zwischen der letzten Pfadprüfung und `rename` bleibt ein winziges Zeitfenster. Handle-basiertes
  Umbenennen (`renameat` mit Verzeichnisdeskriptoren, Windows-Handle-Rename) ist nicht gebaut: Der
  Aufwand steht in keinem Verhältnis, weil der schlimmste Fall ein falsch verschobener oder in den
  Papierkorb gelegter Pfad im Besitz desselben Nutzers ist (wiederherstellbar; kein Löschen, keine
  Codeausführung, kein Upload unter fremdem Konto).
- Die Handle-Prüfungen unter macOS und Windows sind nur in CI übersetzt, nicht auf echten Geräten getestet.

## Anmeldedaten beim Abmelden

- Der Widerruf des Refresh-Tokens startet vor dem Löschen und geht immer an den Issuer der alten Konfiguration.
- Tokens werden mit Server und Issuer gespeichert und bei Abweichung verworfen.
- Scheitert das Löschen im Speicher, zeigt die App «Abmeldung unvollständig»; der Zustand im Arbeitsspeicher ist weg.
- Eine Sperrmarke, die `wiederherstellen()` alte Werte ignorieren und das Löschen beim Start wiederholen lässt, gibt es nur auf macOS
  (`SicherSpeicher`). Auf Windows und Linux fehlt sie: Ein Schlüsselbund-Löschfehler bleibt dort bis zur nächsten Abmeldung
  bestehen, die gespeicherten Werte gehören aber weiterhin zu Server und Issuer und werden bei Abweichung verworfen. Der
  Aufwand für eine plattformübergreifende Marke steht nicht im Verhältnis zum Risiko.
- Kann unter macOS die Sperrmarke selbst nicht geschrieben werden (Platte voll, Rechte), steht das nur im Protokoll. Dann
  können alte Schlüsselbund-Werte nach einem fehlgeschlagenen Löschen beim nächsten Start wieder gelesen werden; sie gehören
  weiter zu Server und Issuer und werden bei Abweichung verworfen. Nicht weiter abgesichert, siehe oben.
- Interne Abmeldungen (401, ungültiges Refresh-Token) ändern nichts am Ergebnis «nicht angemeldet», auch wenn das Löschen im
  Speicher scheitert; der Fehler steht im Protokoll, bei der Abmeldung durch den Nutzer zeigt die App «Abmeldung unvollständig».
