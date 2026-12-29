# Plan: Die Vorschau im IDE-Modus folgt der Cursorzeile des Editors und setzt Formeln in Markdown

**Stand:** 2026-12-29 · Schritt 1 von 8 · arbeitet

**Ziel.** Im IDE-Modus (`conspectus ide`) springt die Vorschau rechts auf die Stelle, an der der Cursor im nvim in der Mitte steht: bei LaTeX auf die Stelle im PDF, bei Markdown auf den Absatz der gerenderten Note. In gerenderten Markdown-Notes stehen `$…$` und `$$…$$` als gesetzte Formeln statt als Rohtext. Danach lässt sich LaTeX und eine Note mit Formeln in einem Fenster schreiben, ohne Perlege daneben.

**Fertig, wenn:** `swift build` ohne Warnung und `swift test` grün sind, und in einem echten `conspectus ide`-Fenster (a) die nvim-Taste für den Sprung das PDF auf die richtige Seite bringt und die Zeile markiert, (b) dieselbe Taste in einer Note die gerenderte Ansicht zum Absatz rollt, (c) eine Note mit Formeln diese gesetzt zeigt, hell und dunkel.

## Schritte

1. → Kern, Zeilensprung: Nachricht `@EDITOR_LINE:<zeile>:<quelle>[<TAB><pdf>]` parsen, Ausgabe von `synctex view` parsen, Zeile → Textstelle (Anker) nachschlagen; je mit Test.
2. ○ App, Zeilensprung PDF: FIFO-Nachricht annehmen, `synctex view` fragen, PDF-Ansicht zur Stelle bringen und die Zeile markieren; das PDF bleibt stehen, solange der Editor seine Quelle zeigt.
3. ○ App, Zeilensprung Text: der Markdown-Renderer merkt sich je Block die Quellzeile; gerenderte Note und Quelltext-Ansicht rollen zur Zeile, auch nach dem Neuladen beim Speichern.
4. ○ Kern, Formeln: `$…$` und `$$…$$` vor dem Parsen aus dem Markdown heben (Code ausgenommen), TeX-Dokument für einen Stapel Formeln bauen, Maße aus dem Log lesen; je mit Test.
5. ○ App, Formeln: Stapel mit `pdflatex` setzen, je Formel ein kleines PDF im Cache, als Bild auf der Grundlinie in den Text; ungesetzte oder fehlerhafte Formeln bleiben als Quelltext sichtbar.
6. ○ nvim (dotfiles): im conspectus-Editor schicken die vorhandenen Tasten (`,ls`, `,mj`, `,mJ`, Ansicht nach dem Bauen) die Zeile an conspectus statt an Perlege.
7. ○ Doku: `docs/handbook.md`, `docs/ide-notes.md`, README, `NOTES.md`; in den dotfiles die Notes unter `~/work/resources/dev-environment/`.
8. ○ Echte Probe im Fenster, danach Offenes in `TODO.md` und diesen Plan entfernen.

## Entscheidungen

- Formeln setzt TeX (`pdflatex` mit dem Paket `preview`), nicht MathJax in einer WebKit-Ansicht. Entschieden von Claude am 2026-12-29, gemessen: 5 und 40 Formeln brauchen je 0,33 s in einem Lauf. Grund: der vorhandene Markdown-Renderer, Druck, Textgröße und Themen bleiben eine Heimat; eine WebKit-Ansicht wäre ein zweiter Renderer. Kein neues Swift-Paket; `pdflatex` ist wie `bat` ein optionales Werkzeug, ohne das Formeln Quelltext bleiben.
- Nur `$…$` und `$$…$$` (Pandocs Regeln), nicht `\(…\)` und `\[…\]`: die sind in CommonMark maskierte Klammern.
- Der Rückweg (Klick im PDF → Zeile im Editor) gehört nicht zu diesem Auftrag; er kommt als Punkt in die `TODO.md`.

## Geprüft und nicht geprüft

- Geprüft: `pdflatex` und `synctex` liegen unter `/Library/TeX/texbin`; das Log nennt je Formel Höhe, Tiefe und Breite (`Preview: Snippet n h d w`), ein TeX-Fehler steht vor der Zeile seiner Formel.
- Nicht geprüft: alles Weitere.
