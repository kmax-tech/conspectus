import Foundation
import CryptoKit

// Formulas in a markdown note: `$…$` (inline) and `$$…$$` (display), by
// pandoc's `tex_math_dollars` rules. The markdown parser knows no math — it
// would read `$x^*$ and $y^*$` as emphasis and drop the backslash of `\{` —
// so the formulas are lifted out BEFORE parsing and a token stands in for
// each; the renderer puts the typeset formula where it meets the token.
// Typesetting is TeX's: all formulas of a note go into one document
// (`mathDocument`), one tight page each (LaTeX's `preview` package), and the
// log tells each formula's size and whether it failed (`parsePreviewLog`).
// Everything here is text in, text out; the app runs `pdflatex` and keeps
// the pages.

/// One formula of a note: its TeX source without the dollar signs, and
/// whether it is a display formula (`$$…$$`, set on its own line) or an
/// inline one (`$…$`, set in the text line).
public struct MathFormula: Hashable, Sendable {
    public let tex: String
    public let display: Bool

    public init(tex: String, display: Bool) {
        self.tex = tex
        self.display = display
    }

    /// The formula as it stood in the note, dollar signs included — what is
    /// shown when it cannot be typeset.
    public var source: String { display ? "$$\(tex)$$" : "$\(tex)$" }
}

/// A note with its formulas lifted out.
public struct MathExtraction: Equatable, Sendable {
    /// The markdown with every formula replaced by `mathToken(i)`, `i` its
    /// index in `formulas`.
    public let text: String
    public let formulas: [MathFormula]
    /// For each line of `text` (index 0 = line 1) the 1-based line of the
    /// original it starts on. They differ once a formula that spans several
    /// lines has collapsed into its one-line token.
    public let sourceLines: [Int]

    /// The original's line for line `n` (1-based) of `text`; a line past the
    /// end maps to the last one.
    public func sourceLine(ofTextLine n: Int) -> Int {
        sourceLines[min(max(n, 1), sourceLines.count) - 1]
    }
}

private let tokenOpen: Unicode.Scalar = "\u{E000}"
private let tokenClose: Unicode.Scalar = "\u{E001}"

/// The stand-in for formula `index` in the text handed to the markdown
/// parser: the index between two private-use characters, which no parser
/// rule touches and no note contains.
public func mathToken(_ index: Int) -> String {
    "\(tokenOpen)\(index)\(tokenClose)"
}

/// A stretch of text between formulas, or the formula that stood there.
public enum MathPiece: Equatable, Sendable {
    case text(String)
    case formula(Int)
}

/// Split a string that may contain `mathToken`s into text and formula
/// indices, in order. Text without tokens comes back as one `.text`; empty
/// stretches are left out. A token-open character that no index and close
/// follow stays text. Pure.
public func splitMathTokens(_ s: String) -> [MathPiece] {
    var pieces: [MathPiece] = []
    var text = String.UnicodeScalarView()
    let scalars = Array(s.unicodeScalars)
    var i = 0
    while i < scalars.count {
        if scalars[i] == tokenOpen {
            var j = i + 1
            var digits = ""
            while j < scalars.count, ("0"..."9").contains(scalars[j]) { digits.unicodeScalars.append(scalars[j]); j += 1 }
            if j < scalars.count, scalars[j] == tokenClose, let index = Int(digits) {
                if !text.isEmpty { pieces.append(.text(String(text))); text = String.UnicodeScalarView() }
                pieces.append(.formula(index))
                i = j + 1
                continue
            }
        }
        text.append(scalars[i])
        i += 1
    }
    if !text.isEmpty { pieces.append(.text(String(text))) }
    return pieces
}

/// Put the formulas' sources back for their tokens — for text that is shown
/// verbatim (a code block the extraction did not recognise as one). Pure.
public func restoreMathSource(_ s: String, formulas: [MathFormula]) -> String {
    splitMathTokens(s).map { piece -> String in
        switch piece {
        case .text(let t): return t
        case .formula(let i): return i < formulas.count ? formulas[i].source : mathToken(i)
        }
    }.joined()
}

/// Lift the formulas out of `markdown`. Pandoc's rules:
/// - `$$…$$` is a display formula; it may span lines but no blank line.
/// - `$…$` is an inline formula when the opening `$` has a non-space right
///   after it, the closing `$` a non-space right before it and no digit
///   after it — so `$20,000 and $30,000` stays text. It may span a line
///   break but no blank line, and holds no `$` and no backtick of its own.
/// - `\$` is a literal dollar sign.
/// Left alone: fenced code blocks (``` and ~~~) and inline code spans. An
/// indented code block is not recognised here; the renderer restores the
/// source of any token it finds in code (`restoreMathSource`).
/// A formula that continues over lines of a blockquote loses the `>` at the
/// start of each further line. Text that already contains the token's
/// private-use characters is returned unchanged, without formulas. Pure.
public func extractMath(_ markdown: String) -> MathExtraction {
    let src = Array(markdown.unicodeScalars)
    func unchanged() -> MathExtraction {
        var lines = [1]
        for s in src where s == "\n" { lines.append(lines.count + 1) }
        return MathExtraction(text: markdown, formulas: [], sourceLines: lines)
    }
    if src.contains(tokenOpen) || src.contains(tokenClose) { return unchanged() }

    var out = String.UnicodeScalarView()
    var formulas: [MathFormula] = []
    var sourceLines = [1]
    var sourceLine = 1
    var fence: (mark: Unicode.Scalar, length: Int)? = nil
    var i = 0
    var atLineStart = true

    /// Copy `src[i]` to the output, keeping the line bookkeeping.
    func copy() {
        let s = src[i]
        out.append(s)
        if s == "\n" {
            sourceLine += 1
            sourceLines.append(sourceLine)
            atLineStart = true
        } else {
            atLineStart = false
        }
        i += 1
    }
    /// Index just past the end of the line that starts at or contains `from`.
    func lineEnd(_ from: Int) -> Int {
        var j = from
        while j < src.count, src[j] != "\n" { j += 1 }
        return j
    }
    /// True if only spaces and tabs stand between `from` and the next line end.
    func restOfLineIsBlank(_ from: Int) -> Bool {
        var j = from
        while j < src.count, src[j] != "\n" {
            if src[j] != " ", src[j] != "\t", src[j] != "\r" { return false }
            j += 1
        }
        return true
    }
    /// The fence a line opens or closes: its mark and length, when the line
    /// (after indentation and blockquote marks) starts with at least three
    /// backticks or tildes.
    func fenceAt(_ lineStart: Int) -> (mark: Unicode.Scalar, length: Int)? {
        var j = lineStart
        while j < src.count, src[j] == " " || src[j] == "\t" || src[j] == ">" { j += 1 }
        guard j < src.count, src[j] == "`" || src[j] == "~" else { return nil }
        let mark = src[j]
        var n = 0
        while j < src.count, src[j] == mark { n += 1; j += 1 }
        return n >= 3 ? (mark, n) : nil
    }
    /// Length of the blockquote marks (with the spaces around them) the line
    /// at `lineStart` begins with — 0 outside a blockquote.
    func quotePrefixLength(at lineStart: Int) -> Int {
        var j = lineStart
        var afterLastMark = lineStart
        var sawMark = false
        while j < src.count, src[j] == " " || src[j] == "\t" || src[j] == ">" {
            if src[j] == ">" {
                sawMark = true
                afterLastMark = j + 1
                if afterLastMark < src.count, src[afterLastMark] == " " { afterLastMark += 1 }
            }
            j += 1
        }
        return sawMark ? afterLastMark - lineStart : 0
    }
    /// The same for the line that contains `index`.
    func quotePrefixLength(ofLineContaining index: Int) -> Int {
        var start = index
        while start > 0, src[start - 1] != "\n" { start -= 1 }
        return quotePrefixLength(at: start)
    }
    /// The TeX between `from` and `to`, with line breaks turned into spaces
    /// and, inside a blockquote, the quote marks of the further lines dropped.
    func formulaSource(_ from: Int, _ to: Int, quoted: Bool) -> String {
        var tex = String.UnicodeScalarView()
        var j = from
        while j < to {
            if src[j] == "\n" {
                tex.append(" ")
                j += 1
                if quoted { j += min(quotePrefixLength(at: j), to - j) }
            } else {
                if src[j] != "\r" { tex.append(src[j]) }
                j += 1
            }
        }
        return String(tex).trimmingCharacters(in: .whitespaces)
    }
    /// Replace `src[i..<end]` by the token of a new formula.
    func emit(_ formula: MathFormula, upTo end: Int) {
        out.append(contentsOf: mathToken(formulas.count).unicodeScalars)
        formulas.append(formula)
        for j in i..<end where src[j] == "\n" { sourceLine += 1 }
        i = end
        atLineStart = false
    }
    /// Index of the `$$` that closes a display formula opened before `from`,
    /// or nil: no blank line may come first.
    func displayClose(from: Int) -> Int? {
        var j = from
        while j < src.count {
            if src[j] == "\\" { j += 2; continue }
            if src[j] == "\n", restOfLineIsBlank(j + 1) { return nil }
            if src[j] == "$", j + 1 < src.count, src[j + 1] == "$" { return j }
            j += 1
        }
        return nil
    }
    /// Index of the `$` that closes an inline formula opened before `from`,
    /// or nil. Two things end the attempt instead of being skipped, so that
    /// "$20,000 and $30,000 for `$HOME`" is three dollar signs and not a
    /// formula reaching from one to the next: a `$` right after a space, and
    /// a backtick (a code span starts there; TeX math has no use for one).
    func inlineClose(from: Int) -> Int? {
        var j = from
        while j < src.count {
            if src[j] == "\\" { j += 2; continue }
            if src[j] == "\n", restOfLineIsBlank(j + 1) { return nil }
            if src[j] == "`" { return nil }
            if src[j] == "$" {
                let before = src[j - 1]
                if before == " " || before == "\t" || before == "\n" { return nil }
                let digitAfter = j + 1 < src.count && ("0"..."9").contains(src[j + 1])
                return digitAfter ? nil : j
            }
            j += 1
        }
        return nil
    }
    /// Index just past an inline code span that opens with the backtick run
    /// at `from`, or nil when no run of the same length closes it.
    func codeSpanEnd(from: Int) -> Int? {
        var n = 0
        while from + n < src.count, src[from + n] == "`" { n += 1 }
        var j = from + n
        while j < src.count {
            if src[j] == "\n", restOfLineIsBlank(j + 1) { return nil }
            if src[j] == "`" {
                var m = 0
                while j + m < src.count, src[j + m] == "`" { m += 1 }
                if m == n { return j + m }
                j += m
            } else {
                j += 1
            }
        }
        return nil
    }

    while i < src.count {
        // 1. Fenced code: copied line by line, no formulas inside.
        if atLineStart {
            let here = fenceAt(i)
            if let open = fence {
                let end = lineEnd(i)
                let closes = here.map { $0.mark == open.mark && $0.length >= open.length } ?? false
                while i < end { copy() }
                if i < src.count { copy() }
                if closes { fence = nil }
                continue
            }
            if let here = here {
                fence = here
                let end = lineEnd(i)
                while i < end { copy() }
                if i < src.count { copy() }
                continue
            }
        }
        let s = src[i]
        // 2. A backslash escapes the next character (`\$` is a dollar sign).
        if s == "\\", i + 1 < src.count, src[i + 1] != "\n" {
            copy(); copy()
            continue
        }
        // 3. Inline code is copied whole.
        if s == "`" {
            if let end = codeSpanEnd(from: i) {
                while i < end { copy() }
            } else {
                while i < src.count, src[i] == "`" { copy() }
            }
            continue
        }
        // 4. Formulas.
        if s == "$" {
            let quoted = quotePrefixLength(ofLineContaining: i) > 0
            if i + 1 < src.count, src[i + 1] == "$" {
                if let close = displayClose(from: i + 2) {
                    let tex = formulaSource(i + 2, close, quoted: quoted)
                    if !tex.isEmpty {
                        emit(MathFormula(tex: tex, display: true), upTo: close + 2)
                        continue
                    }
                }
                copy(); copy()   // `$$` without a formula stays text
                continue
            }
            let opens = i + 1 < src.count && src[i + 1] != " " && src[i + 1] != "\t" && src[i + 1] != "\n"
            if opens, let close = inlineClose(from: i + 1) {
                emit(MathFormula(tex: formulaSource(i + 1, close, quoted: quoted), display: false), upTo: close + 1)
                continue
            }
        }
        copy()
    }
    return MathExtraction(text: String(out), formulas: formulas, sourceLines: sourceLines)
}

// MARK: typesetting with TeX

/// Type size of the TeX document the formulas are set in, in points. The
/// renderer scales the pages from this size to the note's body size.
public let mathDocumentFontSize: Double = 10

/// TeX points per PDF point (1 in = 72.27 pt = 72 bp) — the log measures in
/// scaled points (65536 sp = 1 pt), the PDF and AppKit in PDF points.
private let scaledPointsPerPDFPoint = 65536.0 * 72.27 / 72.0

/// The LaTeX document that sets `formulas`, one tight page each, in the
/// text colour `colorHex` (`RRGGBB`). Every formula sits in a `preview`
/// environment in math mode — display formulas in display style — so the
/// log reports its height, depth and width (`parsePreviewLog`). The formula
/// stands in an `\mbox`: bare in the paragraph, TeX would break a long one
/// over two lines at the document's text width. The colour
/// is set inside each environment: the active `preview` package discards
/// everything outside them. The closing `$` stands on its own line: a `%`
/// in a formula then comments out only the rest of its own line. T1 font
/// encoding with Latin Modern, because the default encoding lacks glyphs a
/// German `\text{…}` needs („ fails with "\quotedblbase unavailable in
/// encoding OT1"). Pure.
public func mathDocument(_ formulas: [MathFormula], colorHex: String) -> String {
    var doc = """
        \\documentclass[\(Int(mathDocumentFontSize))pt]{article}
        \\usepackage[T1]{fontenc}
        \\usepackage{lmodern}
        \\usepackage{amsmath,amssymb}
        \\usepackage{xcolor}
        \\usepackage[active,tightpage,lyx]{preview}
        \\setlength\\PreviewBorder{0pt}
        \\begin{document}

        """
    let color = "\\color[HTML]{\(colorHex.uppercased())}"
    for f in formulas {
        doc += "\\begin{preview}\(color)\\mbox{$\(f.display ? "\\displaystyle " : "")\(f.tex)\n$}\\end{preview}\n"
    }
    doc += "\\end{document}\n"
    return doc
}

/// What the log says about one formula of a `mathDocument` run.
public struct PreviewSnippet: Equatable, Sendable {
    /// Which formula: 1-based position in the document.
    public let number: Int
    /// Which page of the PDF holds it (0-based): the pages follow the
    /// snippets in the order the log reports them.
    public let page: Int
    /// Extent above and below the baseline and the width, in PDF points.
    public let height: Double
    public let depth: Double
    public let width: Double
    /// TeX's first error message while setting this formula, nil if none.
    /// TeX carries on after most errors, so a page exists either way; with
    /// an error it does not show what the note says.
    public let error: String?

    public init(number: Int, page: Int, height: Double, depth: Double, width: Double, error: String?) {
        self.number = number
        self.page = page
        self.height = height
        self.depth = depth
        self.width = width
        self.error = error
    }
}

/// Read the formulas' sizes and errors from the log of a `mathDocument`
/// run. The `preview` package (option `lyx`) writes one line per page it
/// ships, `Preview: Snippet <n> <height> <depth> <width>` in scaled points;
/// an error (`! …`) stands in the log before the line of the formula it
/// occurred in. A formula without a line (TeX gave up before it) is missing
/// from the result — the caller decides what that means. Pure.
public func parsePreviewLog(_ log: String) -> [PreviewSnippet] {
    var snippets: [PreviewSnippet] = []
    var pendingError: String? = nil
    for raw in log.split(separator: "\n", omittingEmptySubsequences: true) {
        let line = String(raw)
        if line.hasPrefix("! ") {
            if pendingError == nil { pendingError = String(line.dropFirst(2)) }
            continue
        }
        guard line.hasPrefix("Preview: Snippet ") else { continue }
        let fields = line.dropFirst("Preview: Snippet ".count).split(separator: " ")
        guard fields.count == 4, let number = Int(fields[0]),
              let h = Double(fields[1]), let d = Double(fields[2]), let w = Double(fields[3]) else { continue }
        snippets.append(PreviewSnippet(number: number, page: snippets.count,
                                       height: h / scaledPointsPerPDFPoint,
                                       depth: d / scaledPointsPerPDFPoint,
                                       width: w / scaledPointsPerPDFPoint,
                                       error: pendingError))
        pendingError = nil
    }
    return snippets
}

/// Version of the typesetting recipe (`mathDocument`). Part of every cache
/// key: raise it when the document changes, and formulas set by the old
/// recipe are no longer found.
public let mathRecipeVersion = 1

/// Name under which a typeset formula is cached: a digest of everything
/// that decides how it looks — recipe version, text colour, display or
/// inline, and the TeX source. Pure.
public func mathCacheKey(_ formula: MathFormula, colorHex: String) -> String {
    let material = "\(mathRecipeVersion)\n\(colorHex.uppercased())\n\(formula.display ? "display" : "inline")\n\(formula.tex)"
    return SHA256.hash(data: Data(material.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
}
