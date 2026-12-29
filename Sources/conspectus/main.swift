import Cocoa
import ConspectusCore

// conspectus — a split window: a TUI file manager (yazi by default) running in an
// embedded terminal on the left, a live macOS Quick Look preview on the right.
//
// The file manager drives the preview by writing the hovered absolute path to a
// FIFO whose location is handed to it via the QLPEEK_FIFO env var. yazi does
// this through the bundled conspectus.yazi plugin. Any other TUI can drive it
// too by writing a path to $QLPEEK_FIFO on selection.
//
// Usage:
//   conspectus [path]          # yazi + Quick Look preview; start dir = path or $HOME
//   conspectus split [path]    # two yazi panes side by side (dual-pane copy)
//   conspectus triple [path]   # two yazi panes + preview following the active one
//   conspectus ide [path]      # yazi | nvim | preview — `open` sends files to the one nvim
// The TUI is yazi by default; override with the CONSPECTUS_CMD env var.
//
// In triple mode both yazi instances write to the same FIFO; only the pane
// being navigated emits hover events, so the preview follows the active
// instance without any focus tracking.
//
// Code layout: this file is the bootstrap (CLI parsing, globals, app start).
// Pure helpers live in the ConspectusCore library target (unit-tested);
// Appearance.swift holds theming/rendering; Panel*.swift is the AppKit shell.

/// Write a warning line to stderr. Side effects: writes to stderr.
func warn(_ msg: String) {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
}

/// Report a fatal startup error and exit. Side effects: writes to stderr,
/// terminates the process with exit code 1.
func die(_ msg: String) -> Never {
    warn(msg)
    exit(1)
}

/// Read an on/off env var: on|1|true|yes, off|0|false|no (case-insensitive).
/// Unset → `def`; anything else fails loud and uses `def`. The one grammar
/// for every boolean switch below. Side effects: stderr on a bad value.
func boolEnv(_ name: String, default def: Bool) -> Bool {
    guard let raw = ProcessInfo.processInfo.environment[name]?.lowercased() else { return def }
    switch raw {
    case "on", "1", "true", "yes": return true
    case "off", "0", "false", "no": return false
    default:
        warn("conspectus: \(name) must be on|off (got '\(raw)') — using \(def ? "on" : "off")")
        return def
    }
}

/// How markdown files preview: "render" (native swift-markdown → themed
/// document, the default) or "source" (bat → highlighted markdown source).
/// Toggle at runtime with `M`. Invalid values fail loud → default.
let markdownRenderDefault: Bool = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_MD_MODE"] ?? "render"
    switch raw {
    case "render": return true
    case "source": return false
    default:
        warn("conspectus: CONSPECTUS_MD_MODE must be render|source (got '\(raw)') — using render")
        return true
    }
}()

/// Live preview refresh (CONSPECTUS_WATCH): "on" (default) watches the
/// currently-previewed file and re-renders when it changes on disk — so
/// editing a note in nvim (left) updates the preview (right) on save. "off"
/// disables the watcher.
let watchEnabled = boolEnv("CONSPECTUS_WATCH", default: true)

/// Mouse side buttons (CONSPECTUS_MOUSE_HISTORY, default on): buttons 4 and 5
/// — "back"/"forward" on most mice — step through the hovered yazi pane's
/// directory history, so a folder tree can be browsed with the mouse alone
/// (click a folder row to descend, side button to come back). yazi itself
/// cannot see these buttons (crossterm reports left/middle/right only), so the
/// app translates them into yazi's `back`/`forward` over the DDS. "off" leaves
/// the buttons to whatever the mouse driver does with them; the Go menu
/// (⌘[ / ⌘]) stays either way.
let mouseHistoryEnabled = boolEnv("CONSPECTUS_MOUSE_HISTORY", default: true)

/// FIFO control message asking conspectus to move keyboard focus into the
/// preview pane — written by yazi's `l`/→-on-a-file binding so h/l pane
/// navigation flows from yazi into the preview. Not a path (those are
/// absolute), so it can never collide with a hovered file.
let focusPreviewSentinel = "@FOCUS_PREVIEW"

/// FIFO control message asking conspectus to toggle markdown render↔source —
/// written by yazi's `M` binding so the toggle works from any yazi pane
/// (browsing), not only when the preview itself is focused.
let toggleMarkdownSentinel = "@TOGGLE_MD"

/// FIFO control message asking conspectus to pin/unpin the preview to the
/// current file. Also reachable as ⌘P (app chrome). Pinned, hover events are
/// ignored so the preview stays on the file you are editing (e.g. in Neovide)
/// even when the other yazi pane is navigated. A yazi binding can write this;
/// like the others it is not a path, so it never collides with a hovered file.
let togglePinSentinel = "@TOGGLE_PIN"

/// FIFO control message asking conspectus to bring its window to the front —
/// written by the bundled plugin after it handles a `conspectus-open` DDS
/// message (the shell's `con <dir>`), so opening a directory from the terminal
/// also surfaces the window. Not a path, so it never collides with a hover.
let activateSentinel = "@ACTIVATE"

/// FIFO message prefix for yazi's yank buffer — written by the bundled plugin
/// on every `yank` DDS event as `@YANK:<copy|cut>:<path>\t<path>…` (empty list
/// = buffer cleared). The shortcut bar mirrors it, so WHAT is copied stays
/// visible after navigating away. Prefixed, so it never collides with a hover.
let yankPrefix = "@YANK:"

/// FIFO message prefix for yazi's SORT preference — written by the bundled
/// plugin right before every hover path as `@SORT:<by>:<reverse>:<dir_first>`
/// (ConspectusCore.parseListingSort), so the folder listing orders a folder
/// the way yazi's columns do. Before-every-hover rather than on-change: yazi
/// publishes no sort event, but it re-hovers after every `sort`, so the pair
/// always arrives together. Prefixed, so it never collides with a hover.
let sortPrefix = "@SORT:"

/// FIFO message prefix for where yazi's file list starts: `@LIST_TOP:<rows>`,
/// the number of terminal rows above the list — yazi's header, plus its tab
/// bar when more than one tab is open. Sent with every `@SORT:`; the preview
/// puts the folder listing's rows on the same rows of its pane, so a folder
/// shown beside yazi lines up with it (`alignListingRows`). Prefixed, so it
/// never collides with a hover.
let listTopPrefix = "@LIST_TOP:"

/// FIFO message prefix for where a yazi pane's parent column (the left one)
/// sits: `@PARENT_COL:<peer>:<x>:<width>:<area>` in terminal cells, sent by
/// the plugin whenever the column layout changes (start, window resize, a
/// width the app set). The app keeps its drag handle on the column's edge
/// (`parentColumnChanged`). Prefixed, so it never collides with a hover.
let parentColumnPrefix = "@PARENT_COL:"

/// FIFO message prefix for yazi's SELECTION (Space/v marks) — the plugin's
/// answer to the app's `panesync-selected` DDS request (⌘L), as
/// `@SELECTED:<path>\t<path>…` (empty = nothing selected). Request/answer, not
/// an event stream: yazi publishes no event for selection changes, so the
/// selection can only be pulled on demand, never mirrored live like the yank
/// buffer. Prefixed, so it never collides with a hover.
let selectedPrefix = "@SELECTED:"

/// FIFO message prefix for a REFUSED theme restart — the plugin's answer to a
/// `panesync-restart` it would not honour, as `@RESTART_REFUSED:<peer>:<reason>`
/// (reason `tasks`, `selection`, or `error`; see ConspectusCore/Retheme.swift).
/// Lets the shortcut bar say what the pending re-theme waits for. Prefixed, so
/// it never collides with a hover.
let restartRefusedPrefix = "@RESTART_REFUSED:"

/// FIFO message prefix the ide editor's nvim writes on BufEnter — followed by
/// the active file's absolute path (`@EDITOR_FILE:/abs/path`). conspectus
/// previews it only while the editor pane is focused, so the preview follows
/// the editor. Prefixed (not a bare path) so it's distinct from a yazi hover.
let editorFilePrefix = "@EDITOR_FILE:"

/// FIFO message prefix the ide editor's nvim writes to show its cursor line
/// in the preview — `@EDITOR_LINE:<line>:<source>[\t<pdf>]`
/// (ConspectusCore.parseEditorLineMessage). A TeX source is looked up in its
/// PDF with `synctex view` and the PDF jumps there; any other file scrolls
/// the text preview that shows it (`editorLineArrived`). Prefixed, so it
/// never collides with a hover.
let editorLinePrefix = "@EDITOR_LINE:"

/// FIFO message prefix for yazi's `E C` (dotfiles keymap → bundled plugin,
/// mode `lazycvs`) — `@LAZYCVS:<path>`
/// with the hovered (or first selected) item: the same action as the context
/// menu's "Open in lazycvs", so the key opens the terminal panel instead of
/// running lazycvs inside the yazi pane. Prefixed, so it never collides with
/// a hover.
let lazycvsPrefix = "@LAZYCVS:"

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
let pdfPagePrefix = "@PDFPAGE:"

/// Quick Look fallback toggle (CONSPECTUS_QUICKLOOK): "on" (default) previews
/// the long tail — video, audio, office, fonts, anything not text/image/PDF —
/// through Quick Look. "off" disables it entirely; those files show a short
/// "no native preview" note instead.
///
/// WHY this exists: Quick Look is the one preview path conspectus does NOT own
/// — it renders out-of-process in a private, undocumented system extension, and
/// every preview crash/wedge in the project's history traces to that (the
/// `_teardownScrollers` KVO abort, the WebKit scroller-style crash, the churn
/// wedge). Text, images, and PDFs are already native/in-process; Quick Look now
/// only serves the long tail. A user who never previews those and wants ZERO
/// Quick Look surface (no remote extension ever spawned, no crash class at all)
/// can turn it off and trade long-tail previews for maximum stability. It stays
/// ON by default because the fallback is still useful and the shield guards it.
let quickLookEnabled = boolEnv("CONSPECTUS_QUICKLOOK", default: true)

/// PDF preview mode (CONSPECTUS_PDF_MODE): "page" (default) previews PDFs in
/// the native PDFKit view, page-wise — "perlege light", same keys as perlege
/// when the pane is focused; "continuous" starts that view in continuous
/// scrolling instead; "ql" routes PDFs through Quick Look like any other file
/// (escape hatch). Invalid values fail loud and use the default.
let pdfPreviewMode: String = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_PDF_MODE"] ?? "page"
    guard ["page", "continuous", "ql"].contains(raw) else {
        warn("conspectus: CONSPECTUS_PDF_MODE must be page|continuous|ql (got '\(raw)') — using page")
        return "page"
    }
    return raw
}()

/// Central note libraries (CONSPECTUS_NOTES_DIRS): comma-separated dirs
/// searched flat for `<stem>.md` when a previewed PDF has no local note
/// (sibling / subdirs / symlink target — perlege's lookup, see
/// ConspectusCore/NoteResolver.swift). Default: ~/work/library/notes.
/// A set-but-empty value fails loud and uses the default.
let notesDirs: [String] = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_NOTES_DIRS"]
    let dirs = parseNotesDirs(raw)
    if raw != nil, dirs.isEmpty {
        warn("conspectus: CONSPECTUS_NOTES_DIRS is set but contains no directories — using \(defaultNotesDir)")
        return parseNotesDirs(nil)
    }
    return dirs
}()

/// Preview size cap: files larger than CONSPECTUS_PREVIEW_MAX_MB (default 50)
/// are not previewed — a several-hundred-MB JSON would wedge Quick Look and
/// spike memory. The pane shows a short "too large" note instead. 0 = no cap.
/// Invalid values fail loud and use the default.
let previewMaxBytes: Int = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_PREVIEW_MAX_MB"] ?? "50"
    guard let mb = Int(raw), mb >= 0 else {
        warn("conspectus: CONSPECTUS_PREVIEW_MAX_MB must be a non-negative integer (got '\(raw)') — using 50")
        return 50 * 1_048_576
    }
    return mb * 1_048_576
}()

/// Per-location preview off-switch (CONSPECTUS_PREVIEW_SKIP_DIRS): comma-
/// separated directories under which hovering shows a short note and the
/// preview touches the filesystem NOT AT ALL — no existence check, no size
/// stat, no read, no mtime watch. For network mounts (CephFS behind SMB/NFS,
/// sshfs) where a single blocking filesystem call on a stalled server can
/// beachball the app. Default: unset — preview everywhere. A set-but-empty
/// value fails loud (and previews stay on).
let previewSkipDirs: [String] = {
    guard let raw = ProcessInfo.processInfo.environment["CONSPECTUS_PREVIEW_SKIP_DIRS"] else { return [] }
    let dirs = parseDirList(raw)
    if dirs.isEmpty {
        warn("conspectus: CONSPECTUS_PREVIEW_SKIP_DIRS is set but contains no directories — previews stay on")
    }
    return dirs
}()

/// The mount points of the launcher's automount file (CONSPECTUS_AUTOMOUNT),
/// as the launcher hands them over: CONSPECTUS_AUTOMOUNT_DIRS, one absolute
/// path per line, already `~`-expanded. They are the rows of the mount list
/// and Go ▸ Network Mounts that offer Mount while unmounted. Unset or empty
/// (no file, started without the launcher) is the normal case: no such rows.
let automountPoints: [String] = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_AUTOMOUNT_DIRS"] ?? ""
    return raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
}()

/// The launcher script (CONSPECTUS_LAUNCHER, set by bin/conspectus): what
/// Mount runs as `conspectus automount <mount point>`, so the mount command,
/// its lock and its log stay the launcher's. nil when the app was started
/// without the launcher — then Mount is not offered.
let launcherPath: String? = {
    guard let p = ProcessInfo.processInfo.environment["CONSPECTUS_LAUNCHER"], !p.isEmpty else { return nil }
    return p
}()

/// Split ratio (CONSPECTUS_SPLIT): the terminal panes' *combined* share of the
/// window width, as a fraction — the preview keeps the rest. Applies at every
/// pane count, not just at startup: the preview holds its share when panes are
/// added or removed (⌘D, ⌘E), and the terminal panes divide what is left among
/// themselves. Default 0.667, i.e. a third for the preview: enough for a
/// readable document column while yazi keeps room for long filenames. Lower it
/// (e.g. 0.5 for equal panes) to favour the preview, raise it to favour yazi.
/// Clamped to 0.25…0.75 so neither side collapses. The ratio then scales with
/// window resizes; dividers stay draggable. Invalid values fail loud.
let terminalSplitFraction: CGFloat = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_SPLIT"] ?? "0.667"
    guard let f = Double(raw) else {
        warn("conspectus: CONSPECTUS_SPLIT must be a fraction like 0.667 (got '\(raw)') — using 0.667")
        return 0.667
    }
    return CGFloat(min(0.75, max(0.25, f)))
}()

/// VCS panel height (CONSPECTUS_VCS_PANEL): the share of the window height
/// the terminal panel opens with when it runs lazycvs, lazygit or the git
/// update — a full TUI is cramped in the plain-shell height. Default 0.75:
/// the TUI is the thing being worked in, the panes above only show where
/// yazi stands. Clamped to 0.25…0.9; the layout additionally keeps
/// `minPaneAreaHeight` for the panes above. Only the opening height — the
/// divider stays draggable. Invalid values fail loud.
let vcsPanelShare: CGFloat = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_VCS_PANEL"] ?? "0.75"
    guard let f = Double(raw) else {
        warn("conspectus: CONSPECTUS_VCS_PANEL must be a fraction like 0.75 (got '\(raw)') — using 0.75")
        return 0.75
    }
    return CGFloat(min(0.9, max(0.25, f)))
}()

/// The preview pane's share of the window width — the complement of the
/// terminal share, named because the layout distributes from the preview side
/// (reserve the preview's width first, split the rest among the terminals).
let previewSplitFraction: CGFloat = 1 - terminalSplitFraction

/// Configured body size of the rendered markdown view (CONSPECTUS_MD_FONT_SIZE,
/// default 16); the renderer multiplies it by the session's `textScale`. Headings and every vertical rhythm in MarkdownRender.swift scale off
/// it, so the layout holds at any size. Invalid values fail loud.
let mdFontSize: CGFloat = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_MD_FONT_SIZE"] ?? "16"
    guard let s = Double(raw), s >= 6, s <= 48 else {
        warn("conspectus: CONSPECTUS_MD_FONT_SIZE must be a size between 6 and 48 (got '\(raw)') — using 16")
        return 16
    }
    return CGFloat(s)
}()

/// Measure cap for rendered markdown (CONSPECTUS_MD_MEASURE): the maximum line
/// length in characters, default 68 — the classic 60–75 range where the eye
/// finds the next line without effort. A wide preview pane otherwise sets
/// 150-character lines, which reads far worse than any font choice can repair.
/// The text column is centred and the surplus becomes margin; 0 disables the
/// cap. Only the *rendered* view is capped, never source/`bat` output, where
/// the line length is the file's own. Invalid values fail loud.
let mdMeasureChars: CGFloat = {
    let raw = ProcessInfo.processInfo.environment["CONSPECTUS_MD_MEASURE"] ?? "68"
    guard let n = Double(raw), n == 0 || (n >= 30 && n <= 200) else {
        warn("conspectus: CONSPECTUS_MD_MEASURE must be 0 or 30…200 characters (got '\(raw)') — using 68")
        return 68
    }
    return CGFloat(n)
}()

/// The measure cap in points. A serif face averages ≈ 0.5 em per character, so
/// characters × half the body size is the width that holds them — the body
/// size at the session's `textScale`, so the column keeps its characters per
/// line when the text grows.
func mdMeasurePoints() -> CGFloat { mdMeasureChars * mdFontSize * CGFloat(textScale.factor) * 0.5 }

/// Event diagnosis, off by default: CONSPECTUS_EVENT_LOG=<path> appends one
/// timestamped line per instrumented event (scrolls reaching the Quick Look
/// view, preview requests). Used to tell "events never arrive" (routing bug)
/// from "events arrive but the remote QL extension is dead" (rebuild needed).
/// Side effects: appends to the log file when the env var is set.
let eventLogPath = ProcessInfo.processInfo.environment["CONSPECTUS_EVENT_LOG"]
func logEvent(_ msg: String) {
    guard let path = eventLogPath else { return }
    let line = "\(Date()) \(msg)\n"
    if let fh = FileHandle(forWritingAtPath: path) {
        defer { try? fh.close() }
        fh.seekToEndOfFile()
        fh.write(Data(line.utf8))
    } else if !FileManager.default.createFile(atPath: path, contents: Data(line.utf8)) {
        warn("conspectus: cannot write CONSPECTUS_EVENT_LOG at \(path)")
    }
}

/// Startup timing, off by default: CONSPECTUS_STARTUP_TIMES=1 prints one line
/// per milestone to stderr, in milliseconds since the kernel started the
/// process — so a change to the launch order can be measured from inside
/// (window on screen, yazi requested, first message from yazi) instead of
/// guessed from outside. Side effects: writes to stderr when enabled.
let startupTimesEnabled = ProcessInfo.processInfo.environment["CONSPECTUS_STARTUP_TIMES"] == "1"
let processStartTime: Date = {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else {
        // Timing is a diagnosis aid: without the kernel's start time the
        // marks count from here, and say so.
        warn("conspectus: sysctl(KERN_PROC_PID) failed — startup times count from first use, not from process start")
        return Date()
    }
    let tv = info.kp_proc.p_un.__p_starttime
    return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
}()
func startupMark(_ what: String) {
    guard startupTimesEnabled else { return }
    let ms = Int((Date().timeIntervalSince(processStartTime) * 1000).rounded())
    warn("conspectus startup: +\(ms) ms \(what)")
}

// Windowless commands (`--icon`, `--cvs-status`, …) answer and exit here,
// before the window is set up and before a <path> argument could be taken
// for the start directory (Headless.swift). The cache directory comes first:
// the server checks they run keep their cache under it, and a global of this
// file is set only when its line runs — other files' globals are set on
// first use, so they may read it from then on.
let cacheDir = (NSHomeDirectory() as NSString).appendingPathComponent(".cache/conspectus")

runHeadlessCommandIfAsked()

// One FIFO per instance: a shared path let any new launch (second window,
// test run) unlink the running instance's FIFO and permanently wedge its
// reader in a blocking open() on the orphaned inode — previews then never
// updated again. Stale FIFOs of dead instances are removed at startup.
let fifoPath = (cacheDir as NSString).appendingPathComponent("target-\(getpid())")

// Follow channel for lazycvs in the terminal panel (`lcvs -follow <fifo>`):
// while lazycvs runs there, every directory yazi enters is written into it
// and lazycvs moves its selection along. Per-pid like the FIFO above; exists
// only while that panel is open.
let lazycvsFollowPath = (cacheDir as NSString).appendingPathComponent("lazycvs-follow-\(getpid())")

// Last cwd: yazi writes it here on exit (--cwd-file); a bare `conspectus`
// resumes there, falling back to $HOME.
let lastCwdPath = (cacheDir as NSString).appendingPathComponent("last-cwd")

// nvim RPC socket for `ide` mode: the middle nvim runs `--listen` on it, and
// each yazi pane gets the path as $CONSPECTUS_NVIM so its `open` sends files
// into that one instance (nvim --server … --remote) instead of spawning a new
// editor. Per-pid like the FIFO, so concurrent instances never collide.
let nvimSocketPath = (cacheDir as NSString).appendingPathComponent("nvim-\(getpid()).sock")

// Tab-session state, one file per yazi pane side — deliberately SHARED across
// app runs (that is the point: tabs survive a restart), not per-pid. The
// bundled plugin snapshots every cd into it and restores at startup when
// CONSPECTUS_TABS_RESTORE is "1" (concurrent instances would overwrite each
// other's snapshots — last quit wins, acceptable for a single-user tool).
let tabsFileL = (cacheDir as NSString).appendingPathComponent("tabs-L")
let tabsFileR = (cacheDir as NSString).appendingPathComponent("tabs-R")

let cliArgs    = Array(CommandLine.arguments.dropFirst())
let splitMode  = cliArgs.first == "split" || cliArgs.first == "-s"
let tripleMode = cliArgs.first == "triple" || cliArgs.first == "-3"
let ideMode    = cliArgs.first == "ide"
let rest       = (splitMode || tripleMode || ideMode) ? Array(cliArgs.dropFirst()) : cliArgs
let start     = resolveStart(rest.first(where: { !$0.hasPrefix("-") }), lastCwdFile: lastCwdPath)
let startPath = start.path
// A FILE argument (e.g. from indago's "open in conspectus"): start in its
// parent and hand the file to yazi as the entry, so the cursor lands on it
// and the Quick Look pane previews it immediately.
let startRevealFile = start.revealFile
let command   = ProcessInfo.processInfo.environment["CONSPECTUS_CMD"] ?? "yazi"

// An explicit [path] that doesn't exist falls back to $HOME — say so
// instead of silently starting somewhere the user didn't ask for.
if let w = start.warning { warn(w) }

// Reopen the saved tabs only on a bare start — an explicit [path] means
// "begin HERE, clean". ⌘R relaunches always restore (see relaunchYaziPane).
let tabsRestoreDefault = rest.first(where: { !$0.hasPrefix("-") }) == nil

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Panel()
app.delegate = delegate
app.run()
