# Struktur-Audit conspectus (Swift-Kern), Stand HEAD, 2026-12-29

Nur gelesen: nichts geändert, gebaut oder gestartet. Abkürzung im Text: `C/` = `/Users/max/projects/conspectus/Sources/conspectus/`, `K/` = `/Users/max/projects/conspectus/Sources/ConspectusCore/`. Jede Fundstelle steht trotzdem einmal voll ausgeschrieben in der Tabelle am Ende.

## Verdikt

Die Grundstruktur trägt: Die reine Logik liegt wirklich in `ConspectusCore` (Parser, Klassifizierer, Cache-Format, Mount-Tabelle, alle mit Tests), und für die heiklen Kanäle gibt es je *eine* Heimat (`publishToYazi` für yazi, `runNvimExpr` für nvim, `resolveOnLoginPath` für den PATH, `warn`/`logEvent` fürs Melden). Was nicht trägt, sind drei Dinge, die vor neuen Features vereinfacht werden sollten:

1. **`lastPath` hat drei Bedeutungen** — „was yazi gerade anzeigt“, „was die Vorschau zeigt“ und „was angeheftet ist“. Solange die Vorschau angeheftet ist oder dem Editor folgt, handeln ⌘J, ⌥⌘U, ⇧⌘P, Drucken und das File-Menü (bis zu Umbenennen und Papierkorb) auf der falschen Datei.
2. **Die Vorschau ist kein Modul, sondern ein Bündel offener Views**: Fünf Abdeckungen (QL, PDF, Text, Bild, Liste) mit je eigenem `isHidden`. Wer gerade sichtbar ist, wird in fünf Dateien aus diesen Flags erschlossen. „Eine Liste zeigen“ ist an vier Stellen von Hand nachgebaut, zwei davon vergessen den VCS-Streifen.
3. **`main.swift` ist ein zweiter Kern** (779 Zeilen): Neben dem Start enthält es 15 Env-Einstellungen, das FIFO-Protokoll, fünf kopflose CLI-Modi, den Prozess-Runner und die CVS-/git-Serverprüfung. Dort gilt die Initialisierungsreihenfolge, an der schon ein SIGSEGV hing (NOTES 2026-10-24).

Zahlen: 104 Deklarationen in `Panel.swift`, davon 102 gespeichert und 2 berechnet (`middleTerm`, `previewAttached`). Alle 104 wurden gezählt, nicht nur 40. 55 davon (53 %) berührt nur `Panel.swift` plus höchstens eine Extension, 14 berühren fünf oder mehr Dateien. Prozesse starten an 9 `Process()`-Stellen und 2 `startProcess`-Stellen über 5 verschiedene Muster. In die Vorschau führen 14 Wege; 12 laufen über `update()`, einer umgeht es (Markdown-Umschalter), einer nur teilweise (Cursorzeile).

## 1. Modulgrenzen

| Belang                        | Heimat                                                                                            | Wo es ausläuft                                                                                                                                                       |
|-------------------------------|---------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| yazi-Panes / Terminal         | `C/Panel.swift` (`launch`, `makeTerm`), `C/Panel+Terminal.swift` (Panel, Relaunch, Re-Theme)      | Die Env-Liste der yazi-Pane steht dreimal (F1.3). Die Re-Theme-Zustände rendert `Panel+Layout` (Hinweisleiste).                                                      |
| FIFO-Eingang                  | Leser in `C/Panel+Preview.swift:32-133`, Konstanten in `C/main.swift:83-183`, Body-Parser in `K/` | Drei Heimaten für ein Protokoll (F1.1).                                                                                                                              |
| Vorschau-Weiche nach Dateiart | `requestFilePreview` `C/Panel+Preview.swift:552`                                                  | Eine eigene Reihenfolge im Druck (`C/Panel+Print.swift:64-78`), der Markdown-Umschalter springt direkt in den Text-Renderer (F3.2).                                  |
| PDF-Vorschau                  | `requestFilePreview`-Zweig `C/Panel+Preview.swift:583-621`, `Panel+PDFBar`                        | Der PDF-Zweig lebt nicht in einer `showPDFPreview`-Funktion wie Text und Bild, sondern mitten in der Weiche (39 Zeilen).                                             |
| Text-/Markdown-Vorschau       | `showTextPreview` `C/Panel+Preview.swift:660`                                                     | Die Folge „rendern, Formeln setzen, neu rendern“ steht dreimal (F1.5).                                                                                               |
| Bild / Quick Look             | `showImagePreview`, `requestQLPreview`                                                            | sauber                                                                                                                                                               |
| Editor-Pane + nvim-RPC        | `C/Panel+Layout.swift:742-805` (Pane), `C/Panel+Notes.swift:241` (`runNvimExpr`)                  | Die nvim-Rückfragen sind über Focus, Notes und Layout verteilt. Der eine Kanal `runNvimExpr` ist aber sauber.                                                        |
| Notizen                       | `C/Panel+Notes.swift`                                                                             | `activeNote` wird in Preview gelöscht (`:557-560`) und in Focus gelesen (`:383`).                                                                                    |
| VCS-Streifen                  | `C/Panel+VCSBar.swift`                                                                            | Die Serverprüfung samt Cache-Politik liegt in `main.swift` (F1.4). `setVCSBarVisible` legt die Frames aller fünf Abdeckungen neu (`C/Panel+VCSBar.swift:54`).        |
| Mounts                        | `C/Panel+Mounts.swift` + `K/Mounts.swift`                                                         | `showMountPending` baut die Abdeckungsfolge nach (F2.2).                                                                                                             |
| Layout / Fokus                | `C/Panel+Layout.swift`, `C/Panel+Focus.swift`                                                     | Layout enthält auch Menübau (195 Zeilen), Hinweisleiste und den FIFO-Handler `yankChanged` (`:296`). Focus entscheidet die Editor-Vorschau (`previewTarget` `:382`). |
| Theming                       | `C/Appearance.swift`, Fan-out in `C/Panel.swift:583-604`                                          | `styleFolder` (`C/Panel+Preview.swift:312`) stylt alle Abdeckungen, die PDF- und die VCS-Leiste. Der Fan-out ist zweistufig, die Liste liegt an zwei Orten.          |
| Drucken                       | `C/Panel+Print.swift`                                                                             | Eigene Dateiart-Reihenfolge, eigener Markdown-Aufruf ohne `columnWidth` (F1.5).                                                                                      |

**F1.1** `C/Panel+Preview.swift:63-127` — Das FIFO-Protokoll hat drei Heimaten: Die 14 Präfixe stehen als Konstanten in `C/main.swift:83-183` (100 Zeilen), das Zerlegen der Rahmen erledigt eine `if/else`-Kette im Leser von Preview, und die Bodies parst Core (`parseEditorLineMessage`, `parsePDFPageMessage`, `parseListingSort`, `parseSelectedPaths`, `parseYankMessage`). — Beleg: Zeilen 67-127 gelesen. Jede Nachricht hat einen eigenen `hasPrefix`/`dropFirst`-Zweig, und der Rahmen ist ungetestet. Ein `enum FifoMessage` mit `parseFifoMessage(_:)` in Core würde die Konstanten und die Kette ersetzen und testbar machen. Der Leser gehört nicht in die Vorschau-Datei.

**F1.2** `C/main.swift:39-345` — 15 Env-Einstellungen mit 5 Mustern: `boolEnv` für 4 Schalter, `remoteTTL` für 2, je eine eigene Closure für Bruchzahl mit Begrenzung (`terminalSplitFraction` `:287`, `vcsPanelShare` `:303`, gleicher Code), Ganzzahl (`previewMaxBytes` `:234`), Größe (`mdFontSize` `:320`, `mdMeasureChars` `:336`) und Enum (`markdownRenderDefault` `:56`, `pdfPreviewMode` `:206`). Dazu kommen Lesestellen außerhalb: `C/MathTypeset.swift:15` (`CONSPECTUS_MD_MATH`) und `C/Appearance.swift:132-133` (`CONSPECTUS_FONT`, `CONSPECTUS_FONT_SIZE`). — Beleg: `rg -n "processInfo.environment"`, 21 Treffer gelesen. `Appearance.swift:133` liest `CONSPECTUS_FONT_SIZE` bei **jedem** Aufruf von `terminalFont()` und fällt bei einem kaputten Wert still auf 14 zurück: `Double(env[...] ?? "") ?? 14`. Das verstößt gegen Regel 7 der Repo-CLAUDE.md (laut scheitern). Die Parser sind AppKit-frei und gehören samt Tests nach Core (`parseFraction(raw:default:range:)` usw.). Die Werte gehörten in eine `Settings.swift` außerhalb von `main.swift`: Globale Variablen in anderen Dateien werden verzögert initialisiert, und die Falle aus NOTES 2026-10-24 entfiele.

**F1.3** `C/Panel.swift:398-401`, `C/Panel+Layout.swift:729-732`, `C/Panel+Terminal.swift:376-382` — Das yazi-Env (`QLPEEK_FIFO`, `CONSPECTUS_PEER`, `CONSPECTUS_NVIM`, `CONSPECTUS_TABS_FILE`, `CONSPECTUS_TABS_RESTORE`) ist dreimal von Hand aufgeschrieben. Dazu setzen zwei Stellen `TERM`/`COLORTERM`: `C/Panel.swift:372` und `C/Panel+Terminal.swift:257`. — Beleg: alle drei Stellen gelesen. Sie unterscheiden sich nur in Peer, Tabs-Datei und Restore-Wert. Ein Helfer `yaziEnvironment(peer:restore:)` würde sie ersetzen.

**F1.4** `C/main.swift:497-542` und `C/Panel+VCSBar.swift:165-184` — Die Politik „Cache lesen; wenn frisch, nehmen; sonst prüfen und schreiben“ steht dreimal. Das bloße Lesen samt Frischeprüfung steht noch dreimal: `C/Panel+VCSBar.swift:96-99` und `:114-117` sowie `C/Panel+Preview.swift:1020-1023`. — Beleg: alle sechs Stellen gelesen. Die Plumbing in Core (`K/RemoteCache.swift`) ist dagegen eine Heimat. Vorschlag: eine Shell-Funktion `freshRemoteCheck(_ kind:, key:, runIfMissing:)`. Nebenbefund: Die git-Prüfung nimmt `cvsRemoteErrorTTL` (`C/main.swift:530`, `C/Panel+VCSBar.swift:115,177`), es gibt keinen eigenen Fehler-TTL für git. Außerdem liegen `runCommand`, `runCVSDryRun`, `runGitRemoteCheck` und `readGitFileLocal` (`C/main.swift:590-722`) in der Bootstrap-Datei, obwohl laut `CLAUDE.md` „main.swift (bootstrap, env vars, FIFO sentinels)“ gilt.

**F1.5** `C/Panel+Preview.swift:697-733`, `C/Panel+Print.swift:140-143`, `C/main.swift:562-566` — Die Folge „rendern → `pending` setzen → neu rendern“ steht dreimal, und die drei Fassungen sind auseinandergelaufen. Die Vorschau und die kopflose Ausgabe übergeben `columnWidth`, der Druck nicht. Zu breite Formeln werden auf Papier also nicht auf Spaltenbreite verkleinert. — Beleg: drei Aufrufe gelesen, Default `columnWidth: CGFloat = 0` in `C/MarkdownRender.swift:89`. Gehört als eine Funktion an `MarkdownRenderer`.

**F1.6** `C/Appearance.swift:116-119` widerspricht dem Code: Der Kommentar sagt, `textScale` skaliere „not print“. Gedruckter Markdown läuft aber durch `MarkdownRenderer` (`C/Panel+Print.swift:140`), und dessen `base = mdFontSize * CGFloat(textScale.factor)` (`C/MarkdownRender.swift:66`). Nach ⌘+ wird eine Markdown-Notiz also größer gedruckt, Quelltext nicht (`terminalFont(size: 10)`, `C/Panel+Print.swift:146`). — Beleg: drei Zeilen gelesen.

**F1.7** `C/main.swift:612-614` gegenüber `C/Panel+Preview.swift:228-230` — Es gibt zwei PATH-Politiken. `resolveOnLoginPath` existiert, weil „the app inherits no useful PATH from Spotlight/Hammerspoon“ (`ya`, `bat`, `synctex`, `pdflatex`, `nvim`). `runCommand` findet `cvs` und `git` über `/usr/bin/env` mit dem **geerbten** PATH der App. Gestartet ohne den Launcher, fände die Serverprüfung des VCS-Streifens ein Homebrew-`cvs` nicht. — Beleg: beide Kommentare gelesen. Nicht im Fenster geprüft, ob jeder Start über `bin/conspectus` läuft. Dann wäre es harmlos, aber dann stimmt der Kommentar in Preview nicht.

## 2. Das `Panel`-Objekt

Gezählt mit einem Skript: Für jede der 104 Deklarationen in `C/Panel.swift` wurden die Dateien gezählt, die den Namen als Wort enthalten (`rg -lw <name> C/`). Die Rohliste liegt in `panel-properties-by-file.txt` (neben diesem Bericht). Die mehrdeutigen Namen `split`, `preview`, `window`, `term`, `term2` und `textView` wurden zusätzlich ohne Kommentare, Methodenaufrufe (`.split(`) und Parameterlabels gezählt. Danach berührt `split` nur Layout und Terminal, nicht 12 Dateien.

Verteilung (Dateien je Eigenschaft, `Panel.swift` mitgezählt):

| Dateien |                            Eigenschaften |
|--------:|-----------------------------------------:|
|       1 |                                        3 |
|       2 |                                       52 |
|       3 |                                       22 |
|       4 |                                       11 |
|       5 |                                        3 |
|       6 |                                        5 |
|     7–9 |                                        5 |
|  12, 16 | 3 (Rohzählung; bereinigt kleiner, s. o.) |

**Gruppen mit genau einem Besitzer** (Kandidaten für einen eigenen Typ, der aus dem Panel herausgezogen wird):

| Gruppe            | Eigenschaften                                                                                                                                                                                                                            | Berührt von                                            |
|-------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------|
| yazi-Re-Theme     | `yaziRestartArmedUntil`, `yaziRethemeDeadline`, `yaziRethemeRetry`, `yaziRethemeRetryInterval`, `yaziRethemeTimeout` (nur Terminal); `yaziRethemePending`, `yaziRethemeRefusals`, `yaziRethemeNote` (Terminal + Hinweisleiste in Layout) | 8 Eigenschaften, eine Zustandsmaschine → `YaziRetheme` |
| Notiz-Folgen      | `activeNotePinned`, `autoNoteBuffers` (nur Notes), `lastEditorNotePush` (Notes + ein Reset in Layout `:766`), `noteButton` (Notes + PDFBar); `activeNote` zusätzlich Focus und Preview                                                   | → `NoteFollower`                                       |
| lazycvs-Follow    | `lazycvsFollowFD`, `lazycvsFollowedDir`, `lazycvsCommand`, `lazygitCommand`                                                                                                                                                              | nur Terminal                                           |
| Elternspalte      | `parentColumns`, `parentColumnWanted`, `parentColumnHandles` (`yaziListTop` teilt sie mit Preview)                                                                                                                                       | nur ParentColumn                                       |
| PDF-Leiste        | `pdfBar`, `pdfPageLabel`, `pdfZoomLabel`, `pdfRecolored`                                                                                                                                                                                 | nur PDFBar                                             |
| Spickzettel       | `cheatPanel`, `cheatText`, `cheatSearch`                                                                                                                                                                                                 | nur CheatSheet                                         |
| Kontextmenü       | `pendingContextMenu`, `contextMenuPath`, `selectionConsumer`, `menuCopyPending`, `servicesMenu`                                                                                                                                          | nur ContextMenu                                        |
| Hinweisleiste     | `hintBar`, `hintStateText`, `hintText`                                                                                                                                                                                                   | nur Layout                                             |
| Vorschau-Interna  | `skipDirsStore`, `skipDirsLock`, `skipProbeQueue`, `previewWatchTimer`, `lastPreviewMtime`, `pdfLoadedMtime`, `pendingPDFPage`, `listingSort`, `listingClick`, `batPath`, `yaPath`, `listingGen`, `listingGenLock`                       | nur Preview                                            |
| VCS-Streifen      | `vcsBarText`, `remoteInFlight`                                                                                                                                                                                                           | nur VCSBar                                             |
| Layout-Konstanten | `minPane`, `minTermHeight`, `paneResizeStep`, `splitButton`, `previewButton`, `focusObservation`                                                                                                                                         | nur Layout                                             |

**Echt geteilter Zustand** (fünf und mehr Dateien, bereinigt): `window`, `term`, `term2`, `rightContainer` (7), `previewAttached` (7), `lastPath` (7), `textView`, `textPane`, `pdfView`, `pdfPane`, `folderScroll` (je 6), `previewPinned`, `imageView`, `editorTerm` (je 5).

Daraus folgt: Die Fenster- und Terminal-Referenzen sind zu Recht geteilt. Bei den fünf Abdeckungs-Views (`textPane`, `pdfPane`, `folderScroll`, `imageView`, `preview`) und bei `lastPath` ist es dagegen ein Leck: Fremde Extensions lesen und schalten sie direkt.

**F2.1** `C/Panel.swift:124` `lastPath` — Ein Feld trägt drei Bedeutungen: der yazi-Hover, das Vorschau-Ziel und die angeheftete Datei. Ist die Vorschau angeheftet, kehrt `update` vor der Zuweisung zurück (`C/Panel+Preview.swift:337`, die Zuweisungen stehen in `:345` und `:380`). Folgt die Vorschau dem Editor, setzt `editorFileHover` → `update(...)` (`C/Panel+Focus.swift:396`) `lastPath` auf die Datei aus nvim. Die Leser gehen aber von „wo yazi steht“ aus: `currentYaziDir()` (`C/Panel+Terminal.swift:92-95`), also ⌘J (`:101`), ⌥⌘U (`:243`), Mount im Terminal (`C/Panel+Mounts.swift:235`), das cwd beim Relaunch (`C/Panel+Terminal.swift:374-375`) und Paste-Titel (`C/Panel+ContextMenu.swift:441`); außerdem `cursorTarget()` für alle File-Menü-Aktionen, Umbenennen und Papierkorb eingeschlossen (`C/Panel+ContextMenu.swift:421-423`, Doc: „the item under yazi's cursor (the last hover)“), ⇧⌘P (`C/Panel+Preview.swift:828-833`) und ⌥⌘C/⌘C (`C/Panel+ContextMenu.swift:461`). — Beleg: alle 18 Lesestellen per `rg -n "currentYaziDir\(\)|lastPath"` gelesen. Folge, aus dem Code geschlossen und nicht im Fenster geprüft: Ist eine Datei angeheftet, schickt File ▸ Move to Trash `panesync-act L remove <angeheftete Datei>`. Das Plugin enthüllt diese Datei und löscht sie, nicht die unter dem Cursor. Lösung: zwei Felder, `hoveredPath` (nur die yazi-Hover) und `previewPath`. Der bekannte Thread-Befund (`TODO.md`, Audit 2026-10-13: `update()` schreibt `lastPath` auf dem FIFO-Thread ohne Lock) gehört zum selben Feld und lässt sich dabei mitlösen.

**F2.2** `C/Panel+Preview.swift:537-545` — Welche Abdeckung sichtbar ist, ist kein Zustand, sondern fünf `isHidden`-Flags. Entsprechend wird es an mehreren Stellen erschlossen: `focusPreview` prüft die Kette (`C/Panel+Focus.swift:281-297`), `focusDidChange` setzt vier `allowFocus` zurück (`:342-345`), `showTextPreview` dedupliziert über `textPane.isHidden` (`C/Panel+Preview.swift:661`), `requestQLPreview` über `folderScroll.isHidden` (`:903`), `setTextScale` über `pdfPane.isHidden` (`C/Panel+Layout.swift:664`) und `startMathTypesetting` über `textPane.isHidden` (`C/Panel+Preview.swift:771`). Die Folge „Liste zeigen“ (Watch stoppen, `hideAllCovers`, `lastTextPath = nil`, VCS-Streifen weg, `folderScroll` an) steht viermal: `showFolder` `:1003-1007`, `showMarkedAndClipboard` `:976-979`, `showMountPending` `C/Panel+Mounts.swift:157-160` und `showPreviewMessage` `C/Panel+Preview.swift:927-929`. **Zwei davon vergessen `setVCSBarVisible(false)`**, nämlich ⌘L (`showMarkedAndClipboard`) und ⇧⌘K/Mount (`showMountPending`). — Beleg: `rg -n "setVCSBarVisible\("` ergibt nur 3 Aufrufer (VCSBar `:80`, `:82`, Preview `:928`) plus `showFolder` `:1005`; die beiden fehlenden Funktionen gelesen. Folge, aus dem Code geschlossen: Nach einer Datei in einem CVS- oder git-Ordner zeigen ⌘L und ⇧⌘K über ihrer Liste weiter die VCS-Zeile der vorigen Datei. Vorschlag: `enum PreviewCover { case ql, pdf, text, image, listing }` mit einem `show(_ cover:)`, das Flags, Watch, VCS-Streifen und Dedup setzt.

**F2.3** `C/Panel.swift:145` `lastTextPath`, `:150` `pdfLoadedMtime`, `:167` `lastPreviewMtime`, `:218` `textContent` — Zwei Paare halten fast dasselbe. `lastTextPath` und `textContent?.path` nennen beide die Datei im Textfenster: die erste ab Anforderung, die zweite ab Ankunft. `pdfLoadedMtime` und `lastPreviewMtime` sind beide die mtime der gezeigten Datei: die erste für die PDF-Dedup, die zweite für den Watch. Das „Nullen“ von `lastTextPath` und `pdfLoadedMtime` ist in Wahrheit ein Flag „erzwinge Neu-Rendern“: `C/Panel+Preview.swift:532-533` und `:851`, siebenmal `lastTextPath = nil` (`rg -n lastTextPath`). — Beleg: alle Schreib- und Lesestellen gelesen. Einfacher wäre `update(_ path:, force: Bool)` durchzureichen und die Dedup-Schlüssel nur noch als Schlüssel zu führen.

**F2.4** `C/Panel.swift:200` `editorLine`, `:207` `editorLineLookedUp` — ein Flag-Paar für einen Zustand: Zeile ohne Nachschlagen, Zeile nachgeschlagen, keine Zeile. `editorLineLookedUp` ist ohne `editorLine` bedeutungslos (Doc `:201-206`). → `editorLine: (line: EditorLine, lookedUp: Bool)?`.

## 3. Ein Weg hinein

### Wege, auf denen eine Datei in die Vorschau kommt

| #   | Auslöser                                             | Pfad                                                                                                                                                     | über `update()`? |
|-----|------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------|------------------|
| 1   | yazi-Hover (FIFO)                                    | `C/Panel+Preview.swift:121-126` → `update(s)` **auf dem FIFO-Thread**                                                                                    | ja               |
| 2   | `@PDFPAGE`                                           | `:106-120`, setzt `pendingPDFPage` auf main, `update` auf dem FIFO-Thread                                                                                | ja               |
| 3   | `@EDITOR_FILE`                                       | `editorFileHover` `C/Panel+Focus.swift:391-397` → `previewTarget` → `update`                                                                             | ja               |
| 4   | `@EDITOR_LINE`                                       | `editorLineArrived` `C/Panel+EditorLine.swift:31-55`: Text → `showEditorLineInText` (scrollt nur); TeX → eigene Pin- und Existenzprüfung → `update(pdf)` | teilweise        |
| 5   | Fokus in den Editor                                  | `focusDidChange` → `previewEditorCurrentFile` `C/Panel+Focus.swift:361-372` → `runNvimExpr` → `update`                                                   | ja               |
| 6   | mtime-Watch                                          | Timer `C/Panel+Preview.swift:505-515` → `refreshCurrentPreview` → `update`                                                                               | ja               |
| 7   | Theme-Wechsel                                        | `C/Panel.swift:600` → `refreshCurrentPreview`                                                                                                            | ja               |
| 8   | Textgröße                                            | `C/Panel+Layout.swift:664` → `refreshCurrentPreview` (nicht bei PDF)                                                                                     | ja               |
| 9   | Preview anhängen                                     | `C/Panel+Layout.swift:842`                                                                                                                               | ja               |
| 10  | ⇧⌘P Skip-Schalter                                    | `C/Panel+Preview.swift:839`                                                                                                                              | ja               |
| 11  | `pdflatex` gefunden                                  | `C/Panel+Preview.swift:773`                                                                                                                              | ja               |
| 12  | **Markdown-Umschalter** `M` / Segment / `@TOGGLE_MD` | `setMarkdownRender` `C/Panel+Preview.swift:845-853` → **direkt** `showTextPreview`                                                                       | **nein**         |
| 13  | ⌘P Anheften                                          | `togglePreviewPin` `:791-809`, nur Zustand, eigene `fileExists`-Prüfung                                                                                  | —                |
| 14  | Notiz-Auto-Follow                                    | `resolveNoteAsync` → `pushNoteToEditor` (Ziel ist der Editor, nicht die Vorschau; die Vorschau bleibt über `previewTarget` Fall 1 beim PDF)              | —                |

Eigenständige Listen ohne Datei: ⌘L, ⇧⌘K und Mount; siehe F2.2.

**F3.1** `C/Panel+Preview.swift:333-414` — `update()` ist der richtige Trichter: Pin, Skip-Ordner, Existenz, Generation, Debounce und Detach-Schutz an einer Stelle. Größengrenze, Watch, VCS-Streifen, Notiz und Renderer-Wahl folgen in `requestFilePreview` (`:552-635`). Das ist gut und sollte so bleiben. Zwei Entscheidungen sind trotzdem verdoppelt:
- **Angeheftet?** steht in `update` `:337` und noch einmal in `editorLineArrived` (`C/Panel+EditorLine.swift:44-48`, dort mit Warnung). Die Kopie existiert nur, um laut zu scheitern; ein Rückgabewert von `update` („abgewiesen, weil angeheftet“) würde sie ersetzen.
- **Skip-Ordner?** Der Vertrag „unter Skip-Ordnern kein Dateisystemzugriff, auch nicht auf main“ (`C/Panel.swift:125-139`, `C/Panel+Preview.swift:338-343`) wird **vor** `update` gebrochen: `FileManager.default.fileExists(atPath: pdf)` in `C/Panel+EditorLine.swift:39` und in `previewTarget` `C/Panel+Focus.swift:384`, beide auf main. Liegt eine TeX-Quelle auf einem gesperrten Mount, kann das auf main hängen, also genau der Fall, gegen den die Skip-Liste schützt. — Beleg: beide Zeilen gelesen, beide laufen in Main-Handlern (`DispatchQueue.main.async` in `C/Panel+Preview.swift:98,105`).

**F3.2** `C/Panel+Preview.swift:845-853` — Der Markdown-Umschalter ist der einzige Weg, der an `update` vorbeigeht. Er nullt `lastTextPath` und ruft `showTextPreview(path, generation: bumpListingGeneration())`. Dass das nicht nötig ist, zeigt `startMathTypesetting` `:771-773`, das im gleichen Fall „Markdown neu rendern“ `refreshCurrentPreview()` nimmt. Nebenwirkung des eigenen Wegs: `bumpListingGeneration()` verwirft ein laufendes `updateVCSBar` und `resolveNoteAsync` für dieselbe Datei (beide prüfen `isCurrentListing(gen)`, `C/Panel+VCSBar.swift:69,79`, `C/Panel+Notes.swift:22,31,33`). Ein `M` kurz nach dem Hover kann den VCS-Streifen also leer lassen. Aus dem Code geschlossen, nicht im Fenster geprüft.

**F3.3** `C/Panel+Preview.swift:530-535` — `refreshCurrentPreview` unterscheidet „Inhalt geändert“ nicht von „neue Datei“: Jeder Watch-Tick mit neuer mtime läuft durch den ganzen `requestFilePreview`. Das sind jedes Mal ein `updateVCSBar` (in git-Repos drei `git`-Prozesse, `C/main.swift:711-716`) und ein `resolveNoteAsync` samt nvim-Abfrage. Beim Schreiben in nvim heißt das bei jedem Speichern: drei git-Prozesse und eine RPC-Abfrage. Kein Fehler, aber teuer; der `force`-Parameter aus F2.3 könnte den Unterschied tragen.

**F3.4** `C/Panel+Print.swift:65` und `C/Panel+Preview.swift:583` — Die Dateiart „PDF“ hat keinen Core-Klassifizierer. Beide Stellen prüfen `path.lowercased().hasSuffix(".pdf")`, während Text und Bild `isTextPreviewable`/`isImagePreviewable` aus `K/TextPreview.swift:43,69` nehmen. Der Druck prüft in der Reihenfolge PDF → Bild → Text, die Vorschau in Text → Bild → PDF; das ist harmlos, solange sich die Klassen nicht überschneiden. — Beleg: `rg -n 'hasSuffix\("\.pdf"\)'`, 2 Treffer; Positivprobe: dieselbe Suche findet `C/Panel+Print.swift:65`.

### Dieselbe Frage für die anderen Kanäle

**Prozesse starten** — 9 `Process()`-Stellen und 2 `startProcess` (`rg -n "Process\(\)"`, `rg -n "startProcess\("`):

| Muster                                                                     | Stellen                                                                                                                              |
|----------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------|
| `runCommand` (Timeout, beide Pipes geleert, stdin zu, über `/usr/bin/env`) | `C/main.swift:619`; genutzt von cvs, git (7×), synctex `C/Panel+EditorLine.swift:76`, pdflatex `C/MathTypeset.swift:168`             |
| eigener Prozess, stdout+stderr, ohne Timeout                               | `runNvimExpr` `C/Panel+Notes.swift:241`, `runUnmount` `C/Panel+Mounts.swift:82`, `runAutomount` `C/Panel+Mounts.swift:109`           |
| eigener Prozess mit stdin-Schreiber                                        | `runBat` `C/Panel+Preview.swift:861`                                                                                                 |
| eigener Prozess mit Semaphor-Timeout                                       | `mountResponds` `C/Panel+Mounts.swift:34` (dasselbe wie `runCommand` mit Timeout)                                                    |
| Feuer und vergiss                                                          | `publishToYazi` `C/Panel+Preview.swift:285`, Watchdog-`sample` `C/Panel.swift:534`, `resolveOnLoginPath` `C/Panel+Preview.swift:236` |
| Terminal (SwiftTerm)                                                       | `launch` `C/Panel.swift:384`, `startBottomTerminal` `C/Panel+Terminal.swift:265`                                                     |

**F3.5** `C/Panel+Mounts.swift:34-133` — Drei Mount-Prozesse bauen `runCommand` nach. `runCommand` kann alles, was `runUnmount`, `runAutomount` und `mountResponds` brauchen, bis auf zwei Dinge: einen absoluten Pfad statt `/usr/bin/env` (geht auch über `env`) und Env-Entfernen statt -Hinzufügen (`YAZI_ID = nil`). Auch `runNvimExpr` liest beide Pipes nacheinander (`C/Panel+Notes.swift:249-250`), wovor `runCommand` ausdrücklich schützt (`C/main.swift:615-616`, „a chatty command cannot stall on a full pipe“). Bei großen nvim-Antworten ist das ein Deadlock-Risiko, und `runNvimExpr` hat keinen Timeout: Hängt nvim, bleibt ein Thread für immer stehen. Vorschlag: `runCommand` in eine eigene Datei, um `executable:`, `stdin:` und `removeEnvironment:` erweitert; dann gibt es zwei Muster (synchron mit Timeout, Terminal) statt fünf.

**Programme auf dem Login-PATH finden** — eine Heimat, `resolveOnLoginPath` (`C/Panel+Preview.swift:236`), 3 Aufrufer (`C/Panel.swift:446`, `C/Panel+Layout.swift:748`, `C/Panel+Preview.swift:768`). Gut. Zwei Ausnahmen: der Login-Shell-Fallback in `publishToYazi` (`C/Panel+Preview.swift:293-297`, bewusst und dokumentiert) und F1.7 (`cvs`/`git` über den geerbten PATH). Die Funktion selbst ist allgemein und liegt in der Vorschau-Datei; sie gehört zu einer Prozess-Datei.

**Mit nvim reden** — eine Heimat, `runNvimExpr`, 7 Aufrufer (`rg -c`). Gut, bis auf F3.5.

**Warnungen und Logs** — eine Heimat: `warn`/`die`/`logEvent`/`startupMark` in `C/main.swift:28-37,357-392`. `rg -n "standardError.write|\bprint\(|NSLog\("` findet nur `C/main.swift:29` und `NSLog` in `ConspectusShield/Shield.m:31` (Objective-C, dort richtig). Gut.

**Env-Einstellungen lesen** — siehe F1.2: Die Grammatik ist bei den Schaltern einheitlich (`boolEnv`), bei den Zahlen nicht; drei Dateien lesen.

## 4. Vereinfachungskandidaten

| #   | Stelle                                                                                 | Was                                                                                                                                                                                                               | Beleg                                                          |
|-----|----------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------|
| S1  | `C/Panel+Focus.swift:101-103`                                                          | `IntentFocusPDFView.mouseDown` ruft nur `super`; die Überschreibung tut nichts                                                                                                                                    | gelesen                                                        |
| S2  | `K/CVS.swift:440-442`                                                                  | `cvsRemoteCachePath` leitet nur an `remoteCachePath` weiter; die App ruft sie nicht, nur Tests (`CVSTests.swift:227,230`)                                                                                         | `rg -n -w "cvsRemoteCachePath\|remoteCachePath" Sources Tests` |
| S3  | `C/Panel+Focus.swift:16-197`                                                           | vier `IntentFocus*`-Klassen wiederholen `allowFocus`, `onFocusLeft`, `acceptsFirstResponder` und den h/←-Zweig; ein Protokoll mit Standardimplementierung oder ein Helfer `handleFocusLeft(event) -> Bool` reicht | gelesen                                                        |
| S4  | F2.3                                                                                   | `lastTextPath`/`textContent`, `pdfLoadedMtime`/`lastPreviewMtime`: zwei Caches je Sache, Nullen als Force-Flag                                                                                                    | s. o.                                                          |
| S5  | F2.4                                                                                   | `editorLine` + `editorLineLookedUp`: ein Flag-Paar                                                                                                                                                                | s. o.                                                          |
| S6  | `C/main.swift:287-310`                                                                 | zwei identische Bruch-Parser (`terminalSplitFraction`, `vcsPanelShare`)                                                                                                                                           | gelesen                                                        |
| S7  | `C/Panel+Terminal.swift:396`                                                           | `yankChanged("copy:")` als Reset (ein FIFO-Body als Steuerbefehl); schon in `TODO.md` notiert                                                                                                                     | gelesen                                                        |
| S8  | `C/Panel+Preview.swift:275-277`                                                        | `sendToYazi` leitet nur weiter (`panesync-\(action)`), 3 Aufrufer; harmlos, aber eine zweite Signatur für denselben Kanal                                                                                         | `rg -n "sendToYazi\("`                                         |
| S9  | `C/Panel+Preview.swift:796-799`, `C/Panel+Print.swift:37`, `C/Panel+Preview.swift:378` | dreimal `fileExists(isDirectory:)` von Hand, obwohl Core `isDirectory` hat (Repo-Regel 11); `update` braucht zusätzlich die Existenz, die beiden anderen nicht unbedingt                                          | gelesen                                                        |

Tote Funktionen: keine gefunden. Geprüft per Skript: alle `func`-Namen in `C/`, die außer ihrer Definition nirgends vorkommen (`rg -w`). Übrig blieben 9 Treffer, alle Protokoll- oder `override`-Methoden (`applicationDidBecomeActive`, `sizeChanged`, `mouseDragged` …). Positivprobe: `updateNoteButton` hat 5 Treffer in 2 Dateien. Unter den öffentlichen Core-Funktionen ist nur S2 ohne App-Aufrufer, bei mehr als nur der Definition.

## Was gut gelöst ist (nicht versehentlich umbauen)

- **Core-Grenze:** reine Parser und Klassifizierer mit Tests, eine Testdatei je Core-Datei (`Tests/ConspectusCoreTests/`, 23 Dateien). Dateisystem-Leser sind als solche dokumentiert.
- **`update()` als Trichter** für Hover, Editor, Refresh, Theme und Anhängen (`C/Panel+Preview.swift:333`), mit einem einzigen Abbruchmechanismus, der Generation (`bumpListingGeneration`, `C/Panel.swift:340`).
- **`previewAttached`** ist aus der View-Hierarchie abgeleitet, kein Flag (`C/Panel.swift:329`).
- **Das Abdeckungsmuster** um die nie versteckte QL-View (`hideAllCovers`). Nur der *Zustand*, wer oben liegt, gehört gebündelt (F2.2), nicht das Muster ersetzt.
- **`publishToYazi`** als einziger DDS-Kanal (16 Aufrufe), **`peerLetter`** als einzige Peer-Zuordnung (`C/Panel+History.swift:121`).
- **`runNvimExpr`** als einziger nvim-Kanal; der Pin-Zustand lebt nur in nvim (`b:conspectus_pinned`).
- **`resolveOnLoginPath`**: eine Login-Shell für N Programme.
- **`K/RemoteCache.swift`**: eine Cache-Plumbing für CVS und git.
- **`warn`/`logEvent`/`startupMark`**: eine Heimat, sonst kein `print`.
- **`skipDirs`-Snapshot** mit Lock und eigener serieller Probe-Queue (`C/Panel+Preview.swift:813`, `C/Panel.swift:139`).

## Empfohlene Reihenfolge vor neuen Features

1. `lastPath` in `hoveredPath` und `previewPath` trennen (F2.1). Dabei den Thread-Befund aus `TODO.md` lösen: `update` nur auf main zustellen, die FIFO-Thread-Arbeit auf den Skip-Check beschränken.
2. `PreviewCover` als ein Zustand mit einem `show(_:)` (F2.2), samt `force` statt Dedup-Nullen (F2.3), Markdown-Umschalter über `refreshCurrentPreview` (F3.2) und einen Skip-Check vor jeder Existenzprüfung (F3.1).
3. `main.swift` entlasten: `Settings.swift` (F1.2), `FifoMessage` nach Core (F1.1), `Process.swift` mit einem erweiterten `runCommand` (F3.5), `VCSRemote.swift` mit einer Cache-Politik (F1.4).
4. Danach eigene Typen für die Gruppen mit einem Besitzer, zuerst `YaziRetheme` (8 Eigenschaften) und `NoteFollower` (5). Der geplante Rückweg „Klick im PDF → Zeile im Editor“ (`TODO.md`) bringt einen weiteren nvim- und synctex-Pfad; er fände dann einen Ort statt eines weiteren Panel-Felds.

## Alle Fundstellen mit vollem Pfad

- `/Users/max/projects/conspectus/Sources/conspectus/Panel.swift:124`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel.swift:398`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Preview.swift:63`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Preview.swift:333`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Preview.swift:537`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Preview.swift:845`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Preview.swift:973`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Mounts.swift:34`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Mounts.swift:156`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+EditorLine.swift:39`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Focus.swift:384`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+ContextMenu.swift:421`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Terminal.swift:92`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Notes.swift:241`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+Print.swift:140`
- `/Users/max/projects/conspectus/Sources/conspectus/Panel+VCSBar.swift:165`
- `/Users/max/projects/conspectus/Sources/conspectus/main.swift:39`
- `/Users/max/projects/conspectus/Sources/conspectus/main.swift:497`
- `/Users/max/projects/conspectus/Sources/conspectus/main.swift:612`
- `/Users/max/projects/conspectus/Sources/conspectus/Appearance.swift:116`
- `/Users/max/projects/conspectus/Sources/conspectus/Appearance.swift:133`
- `/Users/max/projects/conspectus/Sources/ConspectusCore/CVS.swift:440`
