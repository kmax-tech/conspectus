# Plan: CVS Update läuft nur noch in lazycvs, conspectus startet es

**Stand:** 2026-12-06 · Schritt 1 von 6 · arbeitet

**Ziel.** Heute liegt die Update-Logik für CVS zweimal vor: als zsh-Skript in conspectus (`Sources/conspectus/Panel+Terminal.swift`, `cvsUpdateScript` und `cvsForceUpdateScript`) und als Go-Code in lazycvs (`~/projects/lazycvs/tui/app_actions.go`). Danach hat sie eine Heimat: lazycvs. `⌥⌘U` und `⇧⌥⌘U` in conspectus öffnen lazycvs im Terminal-Panel direkt in der Aktion; dort stehen die betroffenen Dateien vor der Rückfrage und die geholten Dateien danach. Die Zeichen in yazi und die Zeile über der Vorschau bleiben in conspectus, sie lesen nur.

**Fertig, wenn:** in einem Wegwerf-Repository `⌥⌘U` den Probelauf als Liste in lazycvs zeigt, `y` das Update fährt und die geholten Dateien auflistet, `⇧⌥⌘U` auch eine schon konfliktbehaftete Datei durch die Server-Version ersetzt und deren alte Fassung als Sicherungskopie liegen bleibt; `go test ./...` in lazycvs und `swift build` (ohne Warnung) plus `swift test` in conspectus sind grün; die beiden zsh-Skripte sind gelöscht.

## Schritte

1. → lazycvs: Force Update auf einem Ordner ersetzt auch Dateien, die schon Konfliktmarken tragen (heute bleiben sie stehen), mit Sicherungskopie `<datei>.lazycvs-backup`; holt wie das Skript neue Ordner und räumt leere weg (`-d -P`). Test gegen ein echtes lokales CVS-Repository, zuerst rot.
2. ○ lazycvs: Startoption `-action update|force-update`. `update` fährt den Probelauf für das Ziel und öffnet einen Dialog mit den betroffenen Dateien (neu auf dem Server, lokal geändert, Konflikt) und der Wahl `y` Update, `r` Server gewinnt, `n` Abbruch. `force-update` öffnet sofort die vorhandene Rückfrage.
3. ○ lazycvs: Nach einem Update zeigt ein Hinweis, welche Dateien geholt wurden und welche jetzt im Konflikt stehen.
4. ○ lazycvs: README, Hilfe, Issue-Notiz; `lcvs build`.
5. ○ conspectus: `openVCSUpdate` startet für CVS `lcvs -action …` über denselben Weg wie „Open in lazycvs"; die Skripte `cvsPanelPrelude`, `cvsUpdateScript`, `cvsForceUpdateScript` entfallen. Alle Leser nachziehen: Handbuch, README, Spickzettel (⌘K), Kontextmenü, NOTES.md.
6. ○ Am echten Fenster prüfen (Wegwerf-Repository), Offenes in `TODO.md`, diesen Plan per `git rm` entfernen.

## Entscheidungen

- Update-Logik zieht nach lazycvs, conspectus ruft es auf (Max, 2026-12-06). Folge: `⌥⌘U` braucht in einem CVS-Checkout ein installiertes `lcvs`; ohne zeigt das Panel dessen Fehlermeldung über einer Shell, wie bei „Open in lazycvs".
- Zuerst die Lücke in lazycvs schließen, dann umziehen (Max, 2026-12-06).
- Das git-Skript (`gitUpdateScript`) bleibt in conspectus: kurz, ohne zweite Heimat; lazygit hat keinen Einstieg „Probelauf, dann pull" (Vorschlag Claude, von Max nicht widersprochen).
- Sicherungskopie in lazycvs' eigener Form `<datei>.lazycvs-backup` statt `.#<datei>.replaced`: lazycvs ignoriert und stellt sie mit einer Taste wieder her (Claude, 2026-12-06).
- Die Tasten `u` und `U` in lazycvs bleiben, wie sie sind; nur der Start über `-action` bekommt den Probelauf-Dialog (Claude, 2026-12-06).
- Offen, bei Max: Soll `u` auf einem Ordner in lazycvs denselben Probelauf-Dialog zeigen wie der Start über `-action`? Dann gäbe es einen Tastendruck mehr vor jedem Ordner-Update, dafür immer die Liste vorher.

## Geprüft und nicht geprüft

- Geprüft (2026-12-06, Wegwerf-Repository im Scratchpad): `cvs -q update -C -d -P sub` lässt zwei Dateien mit Konfliktmarken unverändert stehen, meldet `C sub/f.txt`, `C sub/g.txt` und endet mit Exit 1. lazycvs' `U` auf einem Ordner fährt genau dieses Kommando ohne Nachbehandlung.
- Nicht geprüft: alles Weitere.
