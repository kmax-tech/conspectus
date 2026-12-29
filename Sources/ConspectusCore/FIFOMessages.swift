import Foundation

// The control messages on the preview FIFO: everything a writer sends that is
// not a bare hovered path. Each starts with `@`, which an absolute path never
// does. The bundled yazi plugin (plugins/conspectus.yazi/main.lua) writes most
// of them as string literals; `FIFOMessagesTests` checks the two agree. The
// rest come from outside the repo (the user's yazi keymap, the nvim helper, a
// content search) and are documented in docs/handbook.md.

/// FIFO control message asking conspectus to move keyboard focus into the
/// preview pane — written by yazi's `l`/→-on-a-file binding so h/l pane
/// navigation flows from yazi into the preview. Not a path (those are
/// absolute), so it can never collide with a hovered file.
public let focusPreviewSentinel = "@FOCUS_PREVIEW"

/// FIFO control message asking conspectus to toggle markdown render↔source —
/// written by yazi's `M` binding so the toggle works from any yazi pane
/// (browsing), not only when the preview itself is focused.
public let toggleMarkdownSentinel = "@TOGGLE_MD"

/// FIFO control message asking conspectus to pin/unpin the preview to the
/// current file. Also reachable as ⌘P (app chrome). Pinned, hover events are
/// ignored so the preview stays on the file you are editing (e.g. in Neovide)
/// even when the other yazi pane is navigated. A yazi binding can write this;
/// like the others it is not a path, so it never collides with a hovered file.
public let togglePinSentinel = "@TOGGLE_PIN"

/// FIFO control message asking conspectus to bring its window to the front —
/// written by the bundled plugin after it handles a `conspectus-open` DDS
/// message (the shell's `con <dir>`), so opening a directory from the terminal
/// also surfaces the window. Not a path, so it never collides with a hover.
public let activateSentinel = "@ACTIVATE"

/// FIFO message prefix for yazi's yank buffer — written by the bundled plugin
/// on every `yank` DDS event as `@YANK:<copy|cut>:<path>\t<path>…` (empty list
/// = buffer cleared). The shortcut bar mirrors it, so WHAT is copied stays
/// visible after navigating away. Prefixed, so it never collides with a hover.
public let yankPrefix = "@YANK:"

/// FIFO message prefix for yazi's SORT preference — written by the bundled
/// plugin right before every hover path as `@SORT:<by>:<reverse>:<dir_first>`
/// (ConspectusCore.parseListingSort), so the folder listing orders a folder
/// the way yazi's columns do. Before-every-hover rather than on-change: yazi
/// publishes no sort event, but it re-hovers after every `sort`, so the pair
/// always arrives together. Prefixed, so it never collides with a hover.
public let sortPrefix = "@SORT:"

/// FIFO message prefix for where yazi's file list starts: `@LIST_TOP:<rows>`,
/// the number of terminal rows above the list — yazi's header, plus its tab
/// bar when more than one tab is open. Sent with every `@SORT:`; the preview
/// puts the folder listing's rows on the same rows of its pane, so a folder
/// shown beside yazi lines up with it (`alignListingRows`). Prefixed, so it
/// never collides with a hover.
public let listTopPrefix = "@LIST_TOP:"

/// FIFO message prefix for where a yazi pane's parent column (the left one)
/// sits: `@PARENT_COL:<peer>:<x>:<width>:<area>` in terminal cells, sent by
/// the plugin whenever the column layout changes (start, window resize, a
/// width the app set). The app keeps its drag handle on the column's edge
/// (`parentColumnChanged`). Prefixed, so it never collides with a hover.
public let parentColumnPrefix = "@PARENT_COL:"

/// FIFO message prefix for yazi's SELECTION (Space/v marks) — the plugin's
/// answer to the app's `panesync-selected` DDS request (⌘L), as
/// `@SELECTED:<path>\t<path>…` (empty = nothing selected). Request/answer, not
/// an event stream: yazi publishes no event for selection changes, so the
/// selection can only be pulled on demand, never mirrored live like the yank
/// buffer. Prefixed, so it never collides with a hover.
public let selectedPrefix = "@SELECTED:"

/// FIFO message prefix for a REFUSED theme restart — the plugin's answer to a
/// `panesync-restart` it would not honour, as `@RESTART_REFUSED:<peer>:<reason>`
/// (reason `tasks`, `selection`, or `error`; see ConspectusCore/Retheme.swift).
/// Lets the shortcut bar say what the pending re-theme waits for. Prefixed, so
/// it never collides with a hover.
public let restartRefusedPrefix = "@RESTART_REFUSED:"

/// FIFO message prefix the ide editor's nvim writes on BufEnter — followed by
/// the active file's absolute path (`@EDITOR_FILE:/abs/path`). conspectus
/// previews it only while the editor pane is focused, so the preview follows
/// the editor. Prefixed (not a bare path) so it's distinct from a yazi hover.
public let editorFilePrefix = "@EDITOR_FILE:"

/// FIFO message prefix the ide editor's nvim writes to show its cursor line
/// in the preview — `@EDITOR_LINE:<line>:<source>[\t<pdf>]`
/// (ConspectusCore.parseEditorLineMessage). A TeX source is looked up in its
/// PDF with `synctex view` and the PDF jumps there; any other file scrolls
/// the text preview that shows it (`editorLineArrived`). Prefixed, so it
/// never collides with a hover.
public let editorLinePrefix = "@EDITOR_LINE:"

/// FIFO message prefix for yazi's `E C` (dotfiles keymap → bundled plugin,
/// mode `lazycvs`) — `@LAZYCVS:<path>`
/// with the hovered (or first selected) item: the same action as the context
/// menu's "Open in lazycvs", so the key opens the terminal panel instead of
/// running lazycvs inside the yazi pane. Prefixed, so it never collides with
/// a hover.
public let lazycvsPrefix = "@LAZYCVS:"

/// FIFO message prefix for a hover WITH a PDF page —
/// `@PDFPAGE:<page>:<path>[\t<term>]` (ConspectusCore.parsePDFPageMessage),
/// written by a content search that knows the page of its hit: yazi's `S`
/// picker in its ripgrep-all mode (M-a), whose focus bind sends this instead
/// of the bare path for a PDF hit, with the grepped word as the term. Handled
/// as the same hover a bare path would be, plus the PDF preview opens on that
/// page instead of page 1 and marks the term there. The mark is display-only
/// (PDFKit's highlightedSelections, gone with the next document) — keeping a
/// highlight is perlege's job, showing where the hit is remains preview.
/// Prefixed, so it never collides with a hover.
public let pdfPagePrefix = "@PDFPAGE:"

/// Every control message above, for the check against the plugin.
public let fifoControlMessages: [String] = [
    focusPreviewSentinel, toggleMarkdownSentinel, togglePinSentinel, activateSentinel,
    yankPrefix, sortPrefix, listTopPrefix, parentColumnPrefix, selectedPrefix,
    restartRefusedPrefix, editorFilePrefix, editorLinePrefix, lazycvsPrefix, pdfPagePrefix,
]
