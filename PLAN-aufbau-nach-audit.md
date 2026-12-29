# Plan: Die Befunde des Audits vom 2026-12-29 beheben, in der vereinbarten Reihenfolge

**Stand:** 2026-12-29 · Schritt 6 erledigt, als nächstes Schritt 7 (Doku und TODO, kleine Vereinfachungen, Test der Nachrichten-Präfixe)

**Ziel.** Ein frischer Klon baut. Menü und Tasten treffen die Datei unter yazis Cursor, auch wenn die Vorschau angeheftet ist. Die Vorschau hat einen Zustand statt fünf Schaltern. Der Compiler prüft, welcher Code auf welchem Thread läuft. Jede Logik hat eine Heimat. Register der Befunde: `docs/audits/2026-12-29-structure/README.md`.

**Fertig, wenn:** `swift build` ohne Warnung und `swift test` grün in einem frischen Abzug von HEAD; der Messbau mit voller Thread-Prüfung meldet 0 Stellen; die Fensterprobe am Ende hat ein Mensch gemacht.

## Schritte

Die Nummern in Klammern sind die der „Offenen Entscheidungen“ im Register.

1. ✓ `Package.resolved` ist eingecheckt; ein frischer Abzug baut und besteht die Tests.
2. ✓ `lastPath` ist getrennt in `hoveredPath` (unter yazis Cursor: File-Menü, Kopieren, aktueller Ordner) und `previewPath` (in der Vorschau: Anheften, Aktualisieren, Drucken, Reveal, Rechtsklick in der Vorschau).
3. ✓ `cover` sagt, was die Vorschau zeigt; nur `showCover` schaltet um. ⌘L und ⇧⌘K blenden den VCS-Streifen aus, Quick-Look-Dateien laden nach einer Änderung neu, der Markdown-Umschalter geht über `refreshCurrentPreview`.
4. ✓ Thread-Regeln prüft der Compiler (`StrictConcurrency` in `Package.swift`): `Panel` ist `@MainActor`, jede FIFO-Zeile läuft auf dem Hauptthread (`fifoLineArrived`), `update` fragt die Existenz auf `existenceProbeQueue`, was Threads kreuzt, trägt `Locked` oder `Handover` (`Sources/conspectus/Threads.swift`). 109 beanstandete Stellen → 0. Zwei Prüfleser (Klarheit, Verhalten) sind eingearbeitet, darunter zwei Reihenfolge-Fehler aus dem ersten Entwurf (NOTES 2026-12-29, Threads).
5. ✓ SwiftTerm 1.15.0 → 1.21.0, swift-markdown 0.8.0 → 0.9.0. 1.99.x ist laut eigenem Release-Titel „Preview before 2.0“; die Grenze `..<"1.99.0"` in `Package.swift` hält `swift package update` von ihr fern (vorher hätte `from: "1.2.0"` sie geholt). Sprachmodus bleibt 5, `swift-tools-version` 5.9. Der Sprung auf 2.0 (`getTerminal()` → `withTerminal { … }`, `Sources/conspectus/Panel+Terminal.swift:65`) steht in der TODO.
6. ✓ `main.swift` 779 → 459 Zeilen. Je eine Heimat: Prozessstart mit Warten `runProcess` (`Sources/conspectus/Commands.swift`, sechs Starts umgestellt; draußen mit Grund: `ls`-Probe, `ya pub`, Terminal-Shell), Serverprüfung `cvsRemoteResult`/`gitRemoteResult` (`Sources/conspectus/VCSCommands.swift`, vorher viermal; ein gemeinsamer `remoteErrorTTL`), Markdown mit Formeln `MarkdownTypesetting` (`Sources/conspectus/MarkdownRender.swift`, vorher dreimal), fensterlose Modi in `Sources/conspectus/Headless.swift`. Gewollte Änderungen: nvim-Anfragen enden nach 5 s, eine Notiz wird dann nicht erneut zugestellt; der Druck verkleinert Formeln auf die Papierzeile. Die 15 Einstellungen aus der Umgebung bleiben in `main.swift`.
7. ○ Doku und TODO geradeziehen, kleine Vereinfachungen, Test für die Nachrichten-Präfixe (7, 8).
8. ○ Geschlossene Feldgruppen aus `Panel` in eigene Typen ziehen (5).

## Entscheidungen

- Reihenfolge 1, 2+3, 6, 4, 7, 8, 5: Max, 2026-12-29. Die Thread-Arbeit kommt direkt nach 2+3, weil sie dieselbe Datei trifft (`Panel+Preview.swift`).
- Keine neuen Features, bis 2 und 3 erledigt sind: Max, 2026-12-29.
- SwiftTerm bleibt auf 1.x, bis 2.0 als Release erscheint (1.99.x ist Vorabversion): Claude, 2026-12-29, nach der im Plan vorgesehenen Vorfrage.

## Geprüft und nicht geprüft

- Geprüft: Schritt 1 an einem frischen Abzug (`git archive HEAD`, `swift build` Exit 0, `swift test` 278 Tests Exit 0). Schritte 2 und 3: `swift build` ohne Warnung, `swift test` Exit 0; die Logik selbst liegt in der Fensterschicht und hat keine Tests.
- Schritt 6 geprüft: alle eigenen Quellen neu gebaut, 0 Warnungen; `swift test` 278 Tests Exit 0. Alte Release-Binärdatei gegen neue: `--mount-table`, `--cvs-status`, `--git-remote` gleiche Ausgabe; `--render-markdown` an zwei Notes hell und dunkel pixelgleich (ImageMagick `compare -metric AE` = 0); frische Formeln über den neuen Weg gesetzt, eine kaputte abgelehnt und benannt. Ein Verhaltens-Leser fand keinen Fehler; übernommen: die Druckspalte zieht den Innenrand ab. Nicht übernommen, weil unwahrscheinlich oder kosmetisch: die Login-Shell-Suche liest jetzt auch stderr (hängt nur, wenn ein Hintergrundjob des Profils stderr offen hält); bat-Ausgabe, die kein UTF-8 ist, erscheint mit Ersatzzeichen statt als Klartext.
- Schritt 5 geprüft: alle eigenen Quellen neu gebaut, 0 Warnungen; `swift test` 278 Tests Exit 0; `./build.sh` (Release) Exit 0.
- Schritt 4 geprüft: alle eigenen Quellen neu gebaut, 0 Warnungen; `swift test` 278 Tests Exit 0; `--render-markdown` liefert dasselbe Bild wie vorher. Der Verhaltens-Leser fand keine Thread-Fehler und keine Abweichung bei den Abdeckungen.
- Nicht geprüft im Fenster: (a) Vorschau anheften (⌘P), in yazi auf eine andere Datei gehen, File ▸ Rename: es muss die Datei unter dem Cursor treffen; (b) Datei mit VCS-Streifen zeigen, dann ⌘L und ⇧⌘K: der Streifen muss weg sein; (c) eine Datei, die Quick Look zeigt (z. B. `.docx`), auf der Platte ändern: die Vorschau muss nachladen; (d) `M` auf einer Markdown-Datei schaltet weiter um. (e) zügig durch einen Ordner mit PDFs, Bildern und Text blättern: jede Vorschau erscheint, keine bleibt hängen; (f) auf einen kaputten Symlink gehen: die vorige Vorschau bleibt stehen; (g) hell/dunkel umschalten: Vorschau färbt um; (h) nach dem SwiftTerm-Sprung: im yazi-Bereich tippen, Text markieren und kopieren, schnell mit dem Mausrad scrollen; das Terminal zeichnet weiter; (i) nach Schritt 6: Notiz an nvim senden (ide-Modus), Laufwerk aus- und einhängen (⇧⌘K), eine Note mit Formeln drucken (breite Formel bleibt auf dem Papier), VCS-Streifen in einem CVS- und einem git-Ordner. Allgemein: alles im echten Fenster. Die Sitzung startet kein conspectus-Fenster, weil es den Fokus nimmt.
