import Cocoa
import ConspectusCore
import SwiftTerm

// Appearance: palette plumbing, fonts, and the folder-listing renderer.
// Follow the macOS system appearance: Catppuccin Latte in light mode, Mocha in
// dark. yazi picks its matching flavor by querying our background via OSC 11
// (SwiftTerm answers), so the whole panel stays one coherent theme.

@MainActor func systemIsDark() -> Bool {
    // Read the LIVE effective appearance, not the AppleInterfaceStyle user
    // default: that default is frequently still stale when
    // AppleInterfaceThemeChangedNotification fires, so reading it there installed
    // the OLD palette on a dark<->light switch — and, because we advertise that
    // background to yazi over OSC 11, yazi then picked the wrong flavor too,
    // leaving a washed-out mismatch (e.g. Mocha's pale blue on Latte's light bg)
    // until the next relaunch. effectiveAppearance is current at that moment.
    NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
}

@MainActor func activePalette() -> Palette { systemIsDark() ? mocha : latte }

/// The one accent of the window chrome (Catppuccin blue): the focused pane's
/// border and the titlebar toggles that are switched on.
@MainActor func chromeAccentColor() -> NSColor { nsColor(activePalette().ansi[4]) }

/// Hairline between panes: the text colour at low alpha over the palette
/// background, so the line stays quiet in both Latte and Mocha (the system
/// divider colour is tuned for stock gray chrome, not for our palette).
@MainActor func chromeDividerColor() -> NSColor { nsColor(activePalette().fg).withAlphaComponent(0.14) }

// The four bars of the window — the PDF controls, the markdown toggle, the
// VCS line and the shortcut bar — share one height, one side inset and one
// font, and each is closed off against its content by a hairline
// (`BarEdgeView`), so they read as one system.
let chromeBarHeight: CGFloat = 24
let chromeBarInset: CGFloat = 10
/// Least distance between the shortcut bar's state (left) and its shortcuts (right).
let hintStateGap: CGFloat = 24
func chromeBarFont() -> NSFont { terminalFont(size: 11) }

/// The 1-pt hairline that separates a bar from the content it belongs to.
/// Draws `chromeDividerColor` on every draw and redisplays itself when the
/// appearance flips, so it needs no entry in the theme-change handler.
final class BarEdgeView: NSView {
    enum Edge { case top, bottom }

    /// Add a hairline along `edge` of `bar`; it follows the bar's width.
    static func attach(to bar: NSView, edge: Edge) {
        let y = edge == .top ? bar.bounds.height - 1 : 0
        let line = BarEdgeView(frame: NSRect(x: 0, y: y, width: bar.bounds.width, height: 1))
        line.autoresizingMask = edge == .top ? [.width, .minYMargin] : [.width, .maxYMargin]
        bar.addSubview(line)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        chromeDividerColor().setFill()
        bounds.fill(using: .sourceOver)
    }
}

/// bat theme matching the app's palette (Catppuccin Latte/Mocha, same as the
/// terminal + yazi), or the user's `BAT_THEME` if they set one. Both Catppuccin
/// bat themes ship with recent bat; a missing theme makes bat fall back to its
/// default, which is degraded but not broken.
@MainActor func batTheme() -> String {
    if let t = ProcessInfo.processInfo.environment["BAT_THEME"], !t.isEmpty { return t }
    return systemIsDark() ? "Catppuccin Mocha" : "Catppuccin Latte"
}

/// Turn parsed ANSI runs (from `bat --color=always`) into an attributed string:
/// truecolor foreground per run, bold/italic via font traits, underline as an
/// attribute. `defaultFg` fills runs with no explicit colour; a run's ANSI
/// background is applied when set, otherwise the pane's themed bg shows through.
func renderANSI(_ runs: [AnsiRun], font: NSFont, defaultFg: NSColor) -> NSAttributedString {
    let fm = NSFontManager.shared
    let bold = fm.convert(font, toHaveTrait: .boldFontMask)
    let italic = fm.convert(font, toHaveTrait: .italicFontMask)
    let boldItalic = fm.convert(bold, toHaveTrait: .italicFontMask)
    let result = NSMutableAttributedString()
    func color(_ c: RGB) -> NSColor {
        NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }
    for run in runs {
        let f = run.bold && run.italic ? boldItalic : run.bold ? bold : run.italic ? italic : font
        var attrs: [NSAttributedString.Key: Any] = [.font: f]
        attrs[.foregroundColor] = run.fg.map(color) ?? defaultFg
        if let bg = run.bg { attrs[.backgroundColor] = color(bg) }   // some bat themes set one
        if run.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        result.append(NSAttributedString(string: run.text, attributes: attrs))
    }
    return result
}


/// SwiftTerm color from a palette hex string (validated by Palette's init;
/// see nsColor in ConspectusCore for why try! is the honest choice here).
func stColor(_ hex: String) -> SwiftTerm.Color {
    let v = try! parseHexColor(hex)
    func chan(_ shift: UInt32) -> UInt16 { UInt16((v >> shift) & 0xff) * 257 }
    return SwiftTerm.Color(red: chan(16), green: chan(8), blue: chan(0))
}

@MainActor func applyTheme(_ t: LocalProcessTerminalView) {
    let p = activePalette()
    t.installColors(p.ansi.map(stColor))
    t.nativeBackgroundColor = nsColor(p.bg)
    t.nativeForegroundColor = nsColor(p.fg)
    t.caretColor            = nsColor(p.cursor)
}

private let textScaleStore = Locked(TextScale.standard)
/// The session's text size (⌘+ / ⌘− / ⌘0, `Panel.setTextScale`): scales the
/// terminal font, the listings, and source and rendered markdown in the
/// preview by one factor. Not the chrome (bars, cheat sheet), not print, not
/// PDFs (they have their own zoom). Written on the main thread only; the
/// renderers read it off the main thread, hence the lock.
var textScale: TextScale {
    get { textScaleStore.value }
    set { textScaleStore.value = newValue }
}

// A Nerd Font so yazi's icon glyphs render. Override with CONSPECTUS_FONT /
// CONSPECTUS_FONT_SIZE; falls back through installed Nerd Fonts, then plain mono.
// Without `size` it is the terminal's font: the configured size × `textScale`.
// `size` is taken as given (the chrome's fixed sizes, the preview's own
// scaled one).
func terminalFont(size overrideSize: Double? = nil) -> NSFont {
    let env = ProcessInfo.processInfo.environment
    let size = overrideSize ?? (Double(env["CONSPECTUS_FONT_SIZE"] ?? "") ?? 14) * textScale.factor
    var names = ["JetBrainsMono Nerd Font Mono", "JetBrainsMono Nerd Font",
                 "Hack Nerd Font Mono", "MesloLGS NF"]
    if let override = env["CONSPECTUS_FONT"], !override.isEmpty { names.insert(override, at: 0) }
    for n in names {
        if let f = NSFont(name: n, size: size) { return f }
    }
    return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
}

/// Size of monospaced text in the preview (source via `bat`, plain fallback,
/// notes like "too large to preview") before `textScale` — one point below
/// the terminal's default, as before the scale existed.
let previewTextSize: Double = 13

/// The preview's monospaced font at the session's text size.
func previewTextFont() -> NSFont { terminalFont(size: previewTextSize * textScale.factor) }

/// Line height of the terminal panes as a multiple of the font's *natural*
/// line height (SwiftTerm's `lineSpacing`: ascent + descent + leading). Same
/// unit and value as wezterm's `line_height`: JetBrains Mono's natural height
/// is 1.32 × size, so 1.32 × 1.136 = 1.5 × size — the line height of every
/// other terminal and editor in the dotfiles (`typography.md`, "The unit trap").
let terminalLineSpacing: CGFloat = 1.136

/// The terminal's cell height — SwiftTerm's own formula
/// (`computeFontDimensions`: ceil of the natural height × `lineSpacing`),
/// so the listings' rows have exactly the pitch of yazi's rows beside them.
func terminalCellHeight() -> CGFloat {
    let f = terminalFont() as CTFont
    return ceil((CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f)) * terminalLineSpacing)
}

/// The terminal's cell width — SwiftTerm's own formula
/// (`computeFontDimensions`: the advance of "W", rounded up to the pixel grid
/// of the screen's backing `scale`), so a position counted in cells lands on
/// the cell the terminal draws there.
func terminalCellWidth(scale: CGFloat) -> CGFloat {
    let f = terminalFont()
    let advance = f.advancement(forGlyph: f.glyph(withName: "W")).width
    return max(1, ceil(advance * scale) / scale)
}

/// Where SwiftTerm puts the baseline inside a cell, measured from the
/// cell's bottom (`drawTerminalContents`: `yOffset = ceil(descent + leading)`);
/// the spare height of a tall cell sits above the glyphs.
func terminalCellBaselineFromBottom() -> CGFloat {
    let f = terminalFont() as CTFont
    return ceil(CTFontGetDescent(f) + CTFontGetLeading(f))
}

/// The paragraph style of every listing in the preview pane (folder,
/// selection, mounts): a fixed line height equal to the terminal's cell, so
/// row n of the listing sits on row n of yazi's pane once the first row is
/// aligned (`alignListingRows`). Callers add their tab stops.
func listingParagraphStyle() -> NSMutableParagraphStyle {
    let para = NSMutableParagraphStyle()
    para.minimumLineHeight = terminalCellHeight()
    para.maximumLineHeight = terminalCellHeight()
    return para
}

// Directory look-ahead for the right pane: Quick Look only shows a folder's
// icon + metadata, so for directories we render the contents ourselves —
// folders first, natural sort, Nerd Font glyphs, Catppuccin colors per type,
// size and modification date as a dimmed column behind the names (the same
// "612.4K  16.10. 14:32" as the yazi size_and_mtime linemode).
// Loading (ConspectusCore.loadFolder: bulk isDirectory keys, sort, cap)
// happens off the main thread; only a screenful is rendered anyway, and
// "… and N more" makes the cut visible.
let folderListingCap = 500
/// Alpha of the secondary text in listings (size/date column, "… and N more",
/// the parent path behind a selected file): one dim for every listing.
let listingDimAlpha = 0.5
/// Width of the name column in characters: longer names are shortened with
/// "…" like yazi does (`truncateName`), so the size/date column stays put —
/// without the cut, a tab past the last stop wraps the column onto the next
/// line. The full name is the row's tooltip.
let folderListingNameColumn = 40

/// Render loaded folder contents in the current theme. Does no I/O — safe to
/// build off the main thread; TextKit layout happens when the result is
/// applied to the text view on main. Every row carries a .link with its URL
/// (directory-flag set accordingly): clicking a folder navigates yazi there,
/// clicking a file previews it in the Quick Look pane.
///
/// `cvs` (from `readCVSStatuses`, nil outside a checkout) adds a sign column
/// in front of the icons — the letters of `cvs -n update` (M, A, R, C, ?), as
/// cvs.yazi shows them in yazi; clean and ignored rows keep a blank cell.
/// `pal` is the theme, read on the main thread by the caller: the renderers
/// here run off it.
func renderListing(_ contents: FolderContents, in dir: String,
                   cvs: [String: CVSFileStatus]? = nil, palette pal: Palette) -> NSAttributedString {
    let fg = nsColor(pal.fg), blue = nsColor(pal.ansi[4])
    let font = terminalFont()
    if let err = contents.error {
        // Folder vanished or lost permission mid-hover — show it in the pane
        // instead of a silently empty listing.
        return NSAttributedString(string: "  (unreadable: \(err))",
                                  attributes: [.font: font, .foregroundColor: fg])
    }
    if contents.entries.isEmpty {
        return NSAttributedString(string: "  (empty)", attributes: [.font: font, .foregroundColor: fg])
    }
    // Date column: one tab stop just past the longest display name (already
    // cut to the column width), measured in the monospace font's advance —
    // glyph + two spaces + name (+ "/").
    let shown = contents.entries.map { truncateName($0.name, isDir: $0.isDir, max: folderListingNameColumn) }
    let longest = shown.map { $0.count }.max() ?? 0
    let advance = ("M" as NSString).size(withAttributes: [.font: font]).width
    let para = listingParagraphStyle()
    let signCells = cvs == nil ? 0 : 2
    para.tabStops = [NSTextTab(textAlignment: .left,
                               location: CGFloat(signCells + 3 + longest + 3) * advance)]
    let dim = fg.withAlphaComponent(listingDimAlpha)
    let now = Date()
    let out = NSMutableAttributedString()
    for (e, name) in zip(contents.entries, shown) {
        let icon = e.isDir ? FileIcon(glyph: "\u{f07b}", color: blue)   // nf-fa-folder for dirs
                           : fileIcon(e.name, pal)
        let url = URL(fileURLWithPath: (dir as NSString).appendingPathComponent(e.name),
                      isDirectory: e.isDir)
        var attrs: [NSAttributedString.Key: Any] =
            [.font: font, .foregroundColor: icon.color, .link: url, .paragraphStyle: para]
        // A cut name shows in full when the mouse rests on the row.
        if name != e.name + (e.isDir ? "/" : "") { attrs[.toolTip] = e.name }
        if let cvs = cvs {
            let status = cvs[e.name] ?? .clean
            let sign = status.sign.isEmpty ? " " : status.sign
            var signAttrs = attrs
            signAttrs[.foregroundColor] = cvsSignColor(status, pal)
            out.append(NSAttributedString(string: sign + " ", attributes: signAttrs))
        }
        out.append(NSAttributedString(string: icon.glyph + "  " + name, attributes: attrs))
        // Monospace: right-pad the size to 7 cells so the dates line up.
        let size = e.size.map(readableSize) ?? "-"
        let date = e.modified.map { listingDate($0, now: now) } ?? ""
        let meta = "\t" + String(repeating: " ", count: max(0, 7 - size.count)) + size + "  " + date
        out.append(NSAttributedString(string: meta + "\n",
                                      attributes: [.font: font, .foregroundColor: dim,
                                                   .link: url, .paragraphStyle: para]))
    }
    if contents.omitted > 0 {
        out.append(NSAttributedString(string: "\n  … and \(contents.omitted) more entries\n",
                                      attributes: [.font: font,
                                                   .foregroundColor: fg.withAlphaComponent(listingDimAlpha)]))
    }
    return out
}

/// Color of a CVS sign in the listing — the same hues cvs.yazi uses in yazi.
func cvsSignColor(_ status: CVSFileStatus, _ pal: Palette) -> NSColor {
    switch status {
    case .modified: return nsColor(pal.ansi[3])            // yellow
    case .added: return nsColor(pal.ansi[2])               // green
    case .removed, .conflict: return nsColor(pal.ansi[1])  // red
    case .unknown: return nsColor(pal.ansi[5])             // magenta
    case .needsUpdate: return nsColor(pal.ansi[4])         // blue
    case .ignored, .clean: return nsColor(pal.fg)          // blank cell anyway
    }
}

/// One titled list on ⌘L's page: yazi's marked files, or its clipboard.
/// `color` is the heading's — the colour of yazi's count badge for the same
/// thing, so the page says in words what the badge only counts.
struct FileListSection {
    let heading: String
    let color: NSColor
    let paths: [String]
    /// Shown instead of rows when `paths` is empty.
    let emptyNote: String
}

/// Render ⌘L's page: each section a heading and its files as a clickable
/// list in the folder-listing style — icon + name per row, the parent
/// directory dimmed behind it (marks and the clipboard span directories, so
/// the name alone would not say WHERE the file is). An empty section keeps
/// its heading and shows its note, so the page always answers both
/// questions. Rows carry the same .link contract as the folder listing —
/// clicking a directory cds yazi there, clicking a file reveals it. Paths
/// keep yazi's order. Does filesystem stats (isDirectory per path) — call
/// off the main thread like `renderListing`'s loader.
func renderFileSections(_ sections: [FileListSection], palette pal: Palette) -> NSAttributedString {
    let fg = nsColor(pal.fg), blue = nsColor(pal.ansi[4])
    let dim = fg.withAlphaComponent(listingDimAlpha)
    let font = terminalFont()
    let rows = listingParagraphStyle()
    let out = NSMutableAttributedString()
    for (i, section) in sections.enumerated() {
        out.append(NSAttributedString(string: (i == 0 ? "" : "\n") + "  \(section.heading)\n\n",
                                      attributes: [.font: font, .foregroundColor: section.color]))
        if section.paths.isEmpty {
            out.append(NSAttributedString(string: "  (\(section.emptyNote))\n",
                                          attributes: [.font: font, .foregroundColor: dim]))
        }
        for path in section.paths {
            let ns = path as NSString
            let name = ns.lastPathComponent
            let isDir = isDirectory(path)
            let icon = isDir ? FileIcon(glyph: "\u{f07b}", color: blue) : fileIcon(name, pal)
            let url = URL(fileURLWithPath: path, isDirectory: isDir)
            out.append(NSAttributedString(string: icon.glyph + "  " + name + (isDir ? "/" : ""),
                                          attributes: [.font: font, .foregroundColor: icon.color,
                                                       .link: url, .paragraphStyle: rows]))
            out.append(NSAttributedString(string: "   " + ns.deletingLastPathComponent + "\n",
                                          attributes: [.font: font, .foregroundColor: dim,
                                                       .paragraphStyle: rows]))
        }
    }
    return out
}

/// The mount list's waiting state ("checking network mounts …", "mounting
/// … "), in the list's heading colour. Does no I/O.
@MainActor func renderMountPending(_ text: String) -> NSAttributedString {
    let pal = activePalette()
    return NSAttributedString(string: "  \(text)\n",
                              attributes: [.font: terminalFont(), .foregroundColor: nsColor(pal.ansi[3]),
                                           .paragraphStyle: listingParagraphStyle()])
}

/// Render the network mounts (⇧⌘K) in the folder-listing style: server icon
/// and mount point per row, source and file system type dimmed behind it.
/// The icon is green when the mount answered within `mountProbeSeconds`, red
/// with "no answer" when it did not; an unmounted automount point is a
/// dimmed row saying "not mounted". Rows carry the listing's .link contract
/// (click reveals the mount point in yazi, double-click enters it), so the
/// context menu on a row offers Unmount or Mount. Does no I/O.
func renderMountListing(_ result: Result<[MountRow], Error>, palette pal: Palette) -> NSAttributedString {
    let fg = nsColor(pal.fg), dim = fg.withAlphaComponent(listingDimAlpha)
    let font = terminalFont()
    let rows: [MountRow]
    switch result {
    case .failure(let error):
        return NSAttributedString(string: "  (cannot read the mount table: \(error))",
                                  attributes: [.font: font, .foregroundColor: nsColor(pal.ansi[1])])
    case .success(let r) where r.isEmpty:
        return NSAttributedString(string: "  (no network mounts)", attributes: [.font: font, .foregroundColor: fg])
    case .success(let r):
        rows = r
    }
    let mounted = rows.filter { $0.item.mounted != nil }.count
    var heading = "\(mounted) network mount\(mounted == 1 ? "" : "s")"
    if rows.count > mounted { heading += ", \(rows.count - mounted) not mounted" }
    heading += " — right-click: Mount / Unmount"
    let out = NSMutableAttributedString(string: "  \(heading)\n\n",
                                        attributes: [.font: font, .foregroundColor: nsColor(pal.ansi[3])])
    let shown = rows.map { ($0.item.mountPoint as NSString).abbreviatingWithTildeInPath }
    let advance = ("M" as NSString).size(withAttributes: [.font: font]).width
    let para = listingParagraphStyle()
    para.tabStops = [NSTextTab(textAlignment: .left,
                               location: CGFloat(3 + (shown.map { $0.count }.max() ?? 0) + 3) * advance)]
    for (row, name) in zip(rows, shown) {
        let url = URL(fileURLWithPath: row.item.mountPoint, isDirectory: true)
        let red = nsColor(pal.ansi[1])
        guard let mount = row.item.mounted else {
            out.append(NSAttributedString(string: "\u{f233}  \(name)\tnot mounted\n",   // nf-fa-server
                                          attributes: [.font: font, .foregroundColor: dim,
                                                       .link: url, .paragraphStyle: para]))
            continue
        }
        out.append(NSAttributedString(string: "\u{f233}  ",
                                      attributes: [.font: font, .foregroundColor: row.responds ? nsColor(pal.ansi[2]) : red,
                                                   .link: url, .paragraphStyle: para]))
        out.append(NSAttributedString(string: name,
                                      attributes: [.font: font, .foregroundColor: nsColor(pal.ansi[4]),
                                                   .link: url, .paragraphStyle: para]))
        out.append(NSAttributedString(string: "\t\(mount.source)  \(mount.fsType)",
                                      attributes: [.font: font, .foregroundColor: dim,
                                                   .link: url, .paragraphStyle: para]))
        if !row.responds {
            out.append(NSAttributedString(string: "  no answer within \(Int(mountProbeSeconds)) s",
                                          attributes: [.font: font, .foregroundColor: red,
                                                       .link: url, .paragraphStyle: para]))
        }
        out.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: para]))
    }
    return out
}
