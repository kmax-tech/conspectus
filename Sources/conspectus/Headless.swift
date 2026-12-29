import Cocoa
import ConspectusCore

// The windowless commands: each answers on stdout and exits before any
// window exists. Scripts, the launcher and the bundled yazi plugins call them,
// so their output formats are contracts (named in each doc comment).

/// Run the windowless command named on the command line, if there is one; it
/// exits the process. Returns when there is none, and the app starts. One
/// command per call: the first one found in this order wins. Side effects:
/// those of the command; exits.
@MainActor
func runHeadlessCommandIfAsked() {
    let args = CommandLine.arguments
    /// The arguments after `flag`, nil when `flag` is absent.
    func after(_ flag: String) -> ArraySlice<String>? {
        args.firstIndex(of: flag).map { args[($0 + 1)...] }
    }
    if let rest = after("--icon"), let out = rest.first { writeIconPNG(to: out) }
    if let rest = after("--cvs-status") {
        guard let dir = rest.first else { die("conspectus: --cvs-status needs a directory") }
        printCVSStatus(of: dir)
    }
    if after("--mount-table") != nil { printMountTable() }
    if let rest = after("--cvs-remote") {
        guard let dir = rest.first else { die("conspectus: --cvs-remote needs a directory") }
        printCVSRemote(of: dir)
    }
    if let rest = after("--git-remote") {
        guard let root = rest.first else { die("conspectus: --git-remote needs a repository directory") }
        printGitRemote(of: root)
    }
    if let rest = after("--render-markdown") {
        guard rest.count >= 2 else { die("conspectus: --render-markdown needs <note.md> <out.pdf>") }
        let parts = Array(rest)
        renderMarkdownPDF(note: parts[0], to: parts[1], dark: parts.count > 2 && parts[2] == "dark")
    }
}

/// `conspectus --icon <path>`: render the app icon to a PNG (install-app.sh
/// turns it into an .icns). The icon itself lives in Icon.swift. Side
/// effects: writes `out`; exits.
@MainActor
private func writeIconPNG(to out: String) -> Never {
    let img = conspectusIcon()
    guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        die("conspectus: could not render the icon to PNG")
    }
    do {
        try png.write(to: URL(fileURLWithPath: out))
    } catch {
        die("conspectus: cannot write icon to \(out): \(error.localizedDescription)")
    }
    exit(0)
}

/// `conspectus --cvs-status <dir>`: one `<status>\t<name>` line per entry
/// that is not clean (status = a `CVSFileStatus` raw value); nothing for a
/// clean directory or one outside any checkout. The bundled cvs.yazi fetcher
/// reads this, so yazi's signs and the pane's folder listing come from the
/// same ConspectusCore code. Side effects: reads `CVS/Entries`; exits.
private func printCVSStatus(of dir: String) -> Never {
    if let read = readCVSStatuses(in: dir) {
        for line in read.malformed { warn("conspectus: \(dir)/CVS/Entries: unparseable line: \(line)") }
        let out = read.statuses.filter { $0.value != .clean }.sorted { $0.key < $1.key }
            .map { "\($0.value.rawValue)\t\($0.key)\n" }.joined()
        FileHandle.standardOutput.write(Data(out.utf8))
    }
    exit(0)
}

/// `conspectus --mount-table`: one `<mount point>\t<source>\t<fs type>` line
/// per mount. The launcher's `is_mounted` reads this instead of `mount`: that
/// command asks every mount with MNT_WAIT and sits two minutes on a FUSE
/// mount whose daemon does not answer — the very mount automount is about to
/// repair. `readMountTable` is MNT_NOWAIT and never touches a server. Side
/// effects: exits.
private func printMountTable() -> Never {
    do {
        let out = try readMountTable().map { "\($0.mountPoint)\t\($0.source)\t\($0.fsType)\n" }.joined()
        FileHandle.standardOutput.write(Data(out.utf8))
    } catch {
        die("conspectus: --mount-table: \(error)")
    }
    exit(0)
}

/// `conspectus --cvs-remote <dir>`: the directory's `CVSRemoteResult` (its
/// `serialized` format), see `cvsRemoteResult`. The bundled cvs.yazi fetcher
/// calls this after the local `--cvs-status`. Nothing with
/// CONSPECTUS_CVS_REMOTE off; a failed run is still a result (`error\t…`),
/// exit 0 — the exit code is for a broken call, not a broken server. Side
/// effects: as `cvsRemoteResult`; exits.
private func printCVSRemote(of dir: String) -> Never {
    if let ttl = cvsRemoteTTL {
        FileHandle.standardOutput.write(Data(cvsRemoteResult(for: dir, ttl: ttl).serialized().utf8))
    }
    exit(0)
}

/// `conspectus --git-remote <repo-root>`: the repository's `GitRemoteResult`
/// (its `serialized` format), see `gitRemoteResult`. Nothing with
/// CONSPECTUS_GIT_REMOTE off; a failed check is still a result. No yazi
/// fetcher calls this (git.yazi shows the local signs); it is for scripts
/// and for checking the preview's line from a shell. Side effects: as
/// `gitRemoteResult`; exits.
private func printGitRemote(of root: String) -> Never {
    if let ttl = gitRemoteTTL {
        FileHandle.standardOutput.write(Data(gitRemoteResult(for: root, ttl: ttl).serialized().utf8))
    }
    exit(0)
}

/// `conspectus --render-markdown <note.md> <out.pdf> [dark]`: typeset a note
/// the way the preview's render mode does — same renderer, same measure,
/// formulas set by TeX — as ONE tall PDF page in the light palette (`dark`:
/// the dark one). `pdflatex` is taken from PATH (a shell has one; the app
/// resolves it through the login shell). Formulas that stayed source are
/// named on stderr, with TeX's message where it refused one; exit 0 as long
/// as the page was written. Side effects: runs pdflatex, writes the formula
/// cache and `outPath`; exits.
@MainActor
private func renderMarkdownPDF(note notePath: String, to outPath: String, dark: Bool) -> Never {
    let palette = dark ? mocha : latte
    guard let note = readTextLeniently(notePath) else { die("conspectus: cannot read \(notePath)") }
    let math = markdownMathEnabled ? MathTypesetter(directory: mathCacheDir) : nil
    math?.pdflatex = "pdflatex"
    let measure = mdMeasurePoints() > 0 ? mdMeasurePoints() : 600
    let rendered = MarkdownTypesetting(palette: palette, math: math, columnWidth: measure).renderWithFormulas(note)
    for formula in rendered.pending { warn("conspectus: not typeset, `pdflatex` is not on PATH: \(formula.source)") }
    for r in rendered.refused { warn("conspectus: TeX refused \(r.formula.source) — \(r.error)") }
    let margin: CGFloat = 24
    let page = NSTextView(frame: NSRect(x: 0, y: 0, width: measure + 2 * margin, height: 100))
    // TextKit 1, like the preview's own view: tables are NSTextTable, which
    // TextKit 2 (the default of a fresh NSTextView) lays out as stacked cells.
    _ = page.layoutManager
    page.isVerticallyResizable = true
    page.isHorizontallyResizable = false
    page.textContainerInset = NSSize(width: margin, height: margin)
    page.textContainer?.widthTracksTextView = true
    page.drawsBackground = true
    page.backgroundColor = nsColor(palette.bg)
    page.textStorage?.setAttributedString(rendered.text)
    page.sizeToFit()
    do {
        try page.dataWithPDF(inside: page.bounds).write(to: URL(fileURLWithPath: outPath))
    } catch {
        die("conspectus: cannot write \(outPath): \(error.localizedDescription)")
    }
    exit(0)
}
