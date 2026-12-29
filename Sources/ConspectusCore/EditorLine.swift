import Foundation

// The editor's cursor line, and where it lands in the preview. In ide mode
// the middle nvim can ask the preview to show the place its cursor is on:
// it writes `@EDITOR_LINE:<line>:<source>[\t<pdf>]` to the FIFO. For a TeX
// source the app asks `synctex view` where that line is in the PDF (SyncTeX
// calls this direction forward search); for a text file shown in the text
// preview it scrolls to the line. Everything here is parsing and lookup — the
// app does the asking and the scrolling.

/// The cursor line the editor reports: `line` (1-based) of the file `source`
/// it is editing, and for a TeX source optionally the `pdf` its build writes
/// (the editor knows the project's root file; the app would have to guess).
public struct EditorLine: Equatable, Sendable {
    public let line: Int
    public let source: String
    public let pdf: String?

    public init(line: Int, source: String, pdf: String? = nil) {
        self.line = line
        self.source = source
        self.pdf = pdf
    }
}

/// Parse the body of an `@EDITOR_LINE:` FIFO message (everything after the
/// prefix): `<line>:<absolute source path>` followed by an optional tab and
/// the absolute path of the PDF. Same shape as `parsePDFPageMessage`: only
/// the FIRST colon separates the number, a tab separates the two paths. An
/// empty PDF field counts as none. Returns nil when the line is not a
/// positive integer or a path is not absolute — the caller warns, never
/// guesses.
public func parseEditorLineMessage(_ body: String) -> EditorLine? {
    guard let colon = body.firstIndex(of: ":"),
          let line = Int(body[..<colon]), line >= 1 else { return nil }
    let rest = body[body.index(after: colon)...]
    let source: String
    var pdf: String? = nil
    if let tab = rest.firstIndex(of: "\t") {
        source = String(rest[..<tab])
        let p = String(rest[rest.index(after: tab)...])
        if !p.isEmpty {
            guard p.hasPrefix("/") else { return nil }
            pdf = p
        }
    } else {
        source = String(rest)
    }
    guard source.hasPrefix("/") else { return nil }
    return EditorLine(line: line, source: source, pdf: pdf)
}

/// Where `synctex view` says a source line is in the PDF: the page (1-based)
/// and the box of the line there. SyncTeX measures in PDF points from the
/// page's TOP-left corner: `h` is the box's left edge, `v` its baseline,
/// `width` and `height` its extent (the height reaches upward from `v`).
public struct SyncTeXHit: Equatable, Sendable {
    public let page: Int
    public let h: Double
    public let v: Double
    public let width: Double
    public let height: Double

    public init(page: Int, h: Double, v: Double, width: Double, height: Double) {
        self.page = page
        self.h = h
        self.v = v
        self.width = width
        self.height = height
    }

    /// The box in PDFKit's page coordinates, whose origin is the page's
    /// BOTTOM-left corner, for a page `pageHeight` points high.
    public func rect(pageHeight: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        (h, pageHeight - v, width, height)
    }
}

/// Parse the standard output of `synctex view -i <line>:0:<source> -o <pdf>`
/// and return its FIRST record. The tool prints one `Output:` … `after:`
/// record per place the line was typeset (a line past the end of the file
/// yields several); the first is the one viewers jump to. Returns nil when
/// the output has no record with a page and all four box values — which is
/// also what the tool prints, with exit status 0, for a source file the PDF
/// was not built from or a PDF without SyncTeX data. Pure.
public func parseSyncTeXView(_ output: String) -> SyncTeXHit? {
    var page: Int?
    var values: [String: Double] = [:]
    var inResult = false
    for raw in output.split(separator: "\n") {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line == "SyncTeX result begin" { inResult = true; continue }
        guard inResult else { continue }
        // A second `Output:` starts the next record — the first one is complete.
        if line.hasPrefix("Output:"), page != nil { break }
        if line == "SyncTeX result end" { break }
        guard let colon = line.firstIndex(of: ":") else { continue }
        let key = String(line[..<colon])
        let value = String(line[line.index(after: colon)...])
        if key == "Page" { page = Int(value) } else if ["h", "v", "W", "H"].contains(key) { values[key] = Double(value) }
    }
    guard let p = page, p >= 1,
          let h = values["h"], let v = values["v"], let w = values["W"], let height = values["H"] else { return nil }
    return SyncTeXHit(page: p, h: h, v: v, width: w, height: height)
}

/// The PDF a TeX source's line is looked up in when the editor named none:
/// the file of the same name beside it (`paper.tex` → `paper.pdf`), which is
/// right for a one-file document and wrong for a chapter that a root file
/// includes — that is why the editor may name the PDF. Pure path arithmetic;
/// whether the file exists is the caller's question.
public func siblingPDF(ofSource source: String) -> String {
    ((source as NSString).deletingPathExtension as NSString).appendingPathExtension("pdf") ?? source + ".pdf"
}

/// True if `path` is a TeX source whose line is looked up in a PDF.
public func isTeXSource(_ path: String) -> Bool {
    (path as NSString).pathExtension.lowercased() == "tex"
}

/// A place in rendered text that a source line maps to: the block starting
/// on `line` (1-based, counted in the file) begins at UTF-16 `offset` of the
/// rendered string.
public struct LineAnchor: Equatable, Sendable {
    public let line: Int
    public let offset: Int

    public init(line: Int, offset: Int) {
        self.line = line
        self.offset = offset
    }
}

/// The rendered offset to show for source `line`: that of the last anchor at
/// or before the line — the block the line lies in. A line above the first
/// anchor (frontmatter, leading blank lines) maps to the first anchor. nil
/// only without anchors. `anchors` must be sorted by line, as the renderer
/// emits them. Pure.
public func anchorOffset(forLine line: Int, in anchors: [LineAnchor]) -> Int? {
    guard let first = anchors.first else { return nil }
    var best = first
    for a in anchors {
        if a.line > line { break }
        best = a
    }
    return best.offset
}

/// UTF-16 offset at which `line` (1-based) starts in `text` — where a view
/// that shows a file's own lines scrolls to. A line past the end maps to the
/// start of the last line: the editor's buffer may be longer than the saved
/// file the preview shows; a line below 1 maps to the first. Lines end at
/// `\n`. Pure.
public func utf16OffsetOfLine(_ line: Int, in text: String) -> Int {
    var starts = [0]
    var offset = 0
    for unit in text.utf16 {
        offset += 1
        if unit == 0x0A { starts.append(offset) }
    }
    // A trailing newline opens no further line.
    if starts.count > 1, starts.last == offset { starts.removeLast() }
    return starts[min(max(line, 1), starts.count) - 1]
}
