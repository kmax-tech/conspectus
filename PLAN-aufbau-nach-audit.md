# Plan: Die Befunde des Audits vom 2026-12-29 beheben, in der vereinbarten Reihenfolge

**Stand:** 2026-12-29 · Schritt 4 von 8 · arbeitet

**Ziel.** Ein frischer Klon baut. Menü und Tasten treffen die Datei unter yazis Cursor, auch wenn die Vorschau angeheftet ist. Die Vorschau hat einen Zustand statt fünf Schaltern. Der Compiler prüft, welcher Code auf welchem Thread läuft. Jede Logik hat eine Heimat. Register der Befunde: `docs/audits/2026-12-29-structure/README.md`.

**Fertig, wenn:** `swift build` ohne Warnung und `swift test` grün in einem frischen Abzug von HEAD; der Messbau mit voller Thread-Prüfung meldet 0 Stellen; die Fensterprobe am Ende hat ein Mensch gemacht.

## Schritte

Die Nummern in Klammern sind die der „Offenen Entscheidungen“ im Register.

1. ✓ `Package.resolved` ist eingecheckt; ein frischer Abzug baut und besteht die Tests.
2. ✓ `lastPath` ist getrennt in `hoveredPath` (unter yazis Cursor: File-Menü, Kopieren, aktueller Ordner) und `previewPath` (in der Vorschau: Anheften, Aktualisieren, Drucken, Reveal, Rechtsklick in der Vorschau).
3. ✓ `cover` sagt, was die Vorschau zeigt; nur `showCover` schaltet um. ⌘L und ⇧⌘K blenden den VCS-Streifen aus, Quick-Look-Dateien laden nach einer Änderung neu, der Markdown-Umschalter geht über `refreshCurrentPreview`.
4. → Thread-Regeln vom Compiler prüfen lassen: `Panel` an den Hauptthread binden, die 97 Stellen beheben, mit den alten Abhängigkeiten (6, erster Teil).
5. ○ SwiftTerm und swift-markdown anheben (6, zweiter Teil).
6. ○ `main.swift` entlasten; je eine Heimat für Prozessstart, Serverprüfung, Markdown mit Formeln (4).
7. ○ Doku und TODO geradeziehen, kleine Vereinfachungen, Test für die Nachrichten-Präfixe (7, 8).
8. ○ Geschlossene Feldgruppen aus `Panel` in eigene Typen ziehen (5).

## Entscheidungen

- Reihenfolge 1, 2+3, 6, 4, 7, 8, 5: Max, 2026-12-29. Die Thread-Arbeit kommt direkt nach 2+3, weil sie dieselbe Datei trifft (`Panel+Preview.swift`).
- Keine neuen Features, bis 2 und 3 erledigt sind: Max, 2026-12-29.

## Geprüft und nicht geprüft

- Geprüft: Schritt 1 an einem frischen Abzug (`git archive HEAD`, `swift build` Exit 0, `swift test` 278 Tests Exit 0). Schritte 2 und 3: `swift build` ohne Warnung, `swift test` Exit 0; die Logik selbst liegt in der Fensterschicht und hat keine Tests.
- Nicht geprüft im Fenster: (a) Vorschau anheften (⌘P), in yazi auf eine andere Datei gehen, File ▸ Rename: es muss die Datei unter dem Cursor treffen; (b) Datei mit VCS-Streifen zeigen, dann ⌘L und ⇧⌘K: der Streifen muss weg sein; (c) eine Datei, die Quick Look zeigt (z. B. `.docx`), auf der Platte ändern: die Vorschau muss nachladen; (d) `M` auf einer Markdown-Datei schaltet weiter um. Allgemein: alles im echten Fenster. Die Sitzung startet kein conspectus-Fenster, weil es den Fokus nimmt.
