import Cocoa
import Markdown
import NaturalLanguage
import ConspectusCore

// Document-quality markdown rendering: swift-markdown parses to an AST, this
// walks it into a themed NSAttributedString (proportional serif body, sized
// headings, inline-code chips, code blocks, lists, blockquotes, rules, links,
// and real tables via NSTextTable). In-process, no WebKit — the "rendered"
// markdown mode. Themed to the app palette so it matches light/dark.
//
// Typographic contract (the part that makes it read like a document):
//   - every vertical measure is a multiple of `base`, so the rhythm survives
//     any CONSPECTUS_MD_FONT_SIZE;
//   - prose hyphenates in the document's own language (`.languageIdentifier`
//     from NLLanguageRecognizer) — without it macOS hyphenates German notes by
//     English patterns; code and headings never hyphenate;
//   - ragged right, not justified: the pane is a column, not a book page, and
//     justification at this measure opens rivers;
//   - plain text runs get real quotes/dashes/ellipses (ConspectusCore's
//     SmartPunctuation), code spans and links stay verbatim.
//
// Formulas (`$…$`, `$$…$$`): lifted out before parsing (ConspectusCore's
// extractMath), typeset by TeX (MathTypeset.swift) and drawn as an image on
// the baseline, scaled to the surrounding type. The renderer only LOOKS UP
// typeset formulas; the ones it does not find stay source and are reported
// in `RenderedMarkdown.pending`, so the caller can have them set and
// render again.

/// Marks a display formula's attachment in the rendered inline content, so
/// the paragraph around it can be split and the formula centred on a line of
/// its own. The value is the formula's index — distinct per formula, so two
/// in a row stay two runs.
private let displayMathKey = NSAttributedString.Key("conspectus.displayMath")

/// Size of a formula relative to the text around it, on top of the plain
/// ratio of the two type sizes. Computer Modern, which TeX sets formulas
/// in, has a lower x-height than the system serif of the body text; at 1.0
/// the formulas look a size too small beside it.
private let mathScale: CGFloat = 1.08

/// A markdown note as the preview shows it: the typeset text, and where each
/// source line's block starts in it — what lets the view scroll to the
/// editor's cursor line. One anchor per top-level block, list item and table
/// row, sorted by line; lines count in the file (frontmatter included).
struct RenderedMarkdown {
    let text: NSAttributedString
    let anchors: [LineAnchor]
    /// Formulas shown as source because no typeset version was found — to
    /// be set (`MathTypesetter.typeset`) before rendering again. Empty when
    /// the renderer has no typesetter.
    let pending: [MathFormula]
    /// Formulas shown as source because TeX refused them, with its message.
    let refused: [RefusedFormula]
}

/// A formula TeX would not set, and TeX's first error message for it.
struct RefusedFormula {
    let formula: MathFormula
    let error: String
}

/// How a note is typeset — palette, formula source, widest formula — and
/// the one way a caller gets it with its formulas: render once, have TeX set
/// what the cache lacked, render again. The preview shows the first render
/// while TeX works; print and `--render-markdown` wait for the second.
struct MarkdownTypesetting {
    let palette: Palette
    /// nil: formulas stay source text.
    let math: MathTypesetter?
    /// Widest a formula may be drawn, in points (`MarkdownRenderer`); 0 = no limit.
    let columnWidth: CGFloat

    /// One render with what the formula cache holds now.
    func render(_ text: String) -> RenderedMarkdown {
        MarkdownRenderer(palette: palette, math: math, columnWidth: columnWidth).render(text)
    }

    /// Have TeX set the formulas `first` left as source, in the palette's
    /// text colour, and render `text` again; nil when there were none or
    /// there is no typesetter (`first` is then final). Blocks while TeX runs
    /// — call off main. Side effects: runs pdflatex, writes the formula cache.
    func settingFormulas(of first: RenderedMarkdown, in text: String) -> RenderedMarkdown? {
        guard !first.pending.isEmpty, let math = math else { return nil }
        math.typeset(first.pending, colorHex: palette.fg)
        return render(text)
    }

    /// Both steps, for a caller that waits for the finished page. Side
    /// effects: as `settingFormulas`.
    func renderWithFormulas(_ text: String) -> RenderedMarkdown {
        let first = render(text)
        return settingFormulas(of: first, in: text) ?? first
    }
}

final class MarkdownRenderer {
    // Base body size at the session's text size (⌘+ / ⌘−); headings and all
    // spacing scale off it.
    private let base: CGFloat = mdFontSize * CGFloat(textScale.factor)
    private let fg, muted, code, codeBg, link, rule: NSColor
    private let mono: NSFont
    /// Line height as a multiple of the font size (the CSS `line-height` of a
    /// readable body text); a fixed point value would tighten as the font grows.
    private let lineHeight: CGFloat = 1.4
    /// Document language for hyphenation + quote style, detected in `render`.
    private var languageID: String?
    private var quoteStyle: SmartPunctuation.Style = .english
    /// Last character emitted — decides whether the next `"` opens or closes,
    /// even when bold/italic splits a sentence into several runs.
    private var lastChar: Character?
    /// Where typeset formulas come from; nil = formulas are ordinary text.
    private let math: MathTypesetter?
    /// The text colour formulas are set in (they are images, not text runs).
    private let mathColorHex: String
    /// Widest a formula may be drawn, in points; wider ones shrink to fit
    /// the column. 0 = no limit.
    private let columnWidth: CGFloat
    /// The note's formulas, by token index — filled by `render`.
    private var formulas: [MathFormula] = []
    private var pending: [MathFormula] = []
    private var refused: [RefusedFormula] = []

    init(palette: Palette, math: MathTypesetter? = nil, columnWidth: CGFloat = 0) {
        self.math = math
        self.columnWidth = columnWidth
        mathColorHex = palette.fg
        fg = nsColor(palette.fg)
        muted = nsColor(palette.fg).withAlphaComponent(0.55)
        code = nsColor(palette.ansi[1])                       // red-ish for inline code
        codeBg = nsColor(palette.fg).withAlphaComponent(0.07) // subtle chip
        link = nsColor(palette.ansi[4])                       // blue
        rule = nsColor(palette.fg).withAlphaComponent(0.2)
        mono = terminalFont(size: base - 1)
    }

    // MARK: fonts (proportional serif for the document look)
    private func serif(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let desc = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)
        var f = desc.flatMap { NSFont(descriptor: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        let fm = NSFontManager.shared
        if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    /// Serif with tabular (fixed-width) figures — table columns of numbers only
    /// line up when the digits share one advance width.
    private func tabularSerif(_ size: CGFloat, bold: Bool = false) -> NSFont {
        let f = serif(size, bold: bold)
        let feature: [NSFontDescriptor.FeatureKey: Int] = [
            .typeIdentifier: kNumberSpacingType,
            .selectorIdentifier: kMonospacedNumbersSelector,
        ]
        let desc = f.fontDescriptor.addingAttributes([.featureSettings: [feature]])
        return NSFont(descriptor: desc, size: size) ?? f
    }

    func render(_ text: String) -> RenderedMarkdown {
        // Hide any YAML frontmatter block in the rendered view (the metadata
        // header); the source view still shows the raw file.
        let body = stripFrontmatter(text)
        // The parser counts lines in `body`; anchors count them in the file.
        let hiddenLines = frontmatterLineCount(text)
        // With a typesetter, the parser sees a token for each formula; a
        // formula over several lines is one token, so the parser's lines
        // are mapped back to the body's.
        let extraction = math != nil ? extractMath(body) : nil
        formulas = extraction?.formulas ?? []
        pending = []
        refused = []
        detectLanguage(body)
        lastChar = nil
        let doc = Document(parsing: extraction?.text ?? body)
        let out = NSMutableAttributedString()
        var anchors: [LineAnchor] = []
        /// Anchor for `node` at `offset` into `out`; nodes without a source
        /// range (none in a parsed document) get none.
        func anchor(_ node: Markup, at offset: Int) {
            guard let parsedLine = node.range?.lowerBound.line else { return }
            let bodyLine = extraction?.sourceLine(ofTextLine: parsedLine) ?? parsedLine
            anchors.append(LineAnchor(line: bodyLine + hiddenLines, offset: offset))
        }
        for child in doc.children {
            let base = out.length
            anchor(child, at: base)
            out.append(renderBlock(child) { anchor($0, at: base + $1) })
        }
        // Trim one trailing newline for tidiness.
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return RenderedMarkdown(text: out, anchors: anchors, pending: pending, refused: refused)
    }

    /// Detect the document language from its opening — hyphenation patterns and
    /// quote glyphs both follow it. A short or ambiguous file yields nil, and
    /// then macOS falls back to the app locale, which is the old behaviour.
    /// Only the first 2000 characters are sampled; that is plenty for a verdict
    /// and keeps a long note from paying for it.
    private func detectLanguage(_ text: String) {
        let sample = String(text.prefix(2000))
        languageID = NLLanguageRecognizer.dominantLanguage(for: sample)?.rawValue
        quoteStyle = SmartPunctuation.style(forLanguage: languageID)
    }

    /// Paragraph style for prose: language-aware hyphenation, proportional line
    /// height, ragged right. `hyphenate: false` for anything where a break
    /// inside a word is wrong (headings, code).
    private func proseStyle(hyphenate: Bool = true) -> NSMutableParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.usesDefaultHyphenation = hyphenate
        ps.lineBreakStrategy = .pushOut      // fewer gappy lines than the default
        ps.lineHeightMultiple = lineHeight
        return ps
    }

    /// Attributes for a prose run: the font, the theme foreground, and the
    /// document language (hyphenation reads it per run, not per paragraph).
    private func proseAttrs(_ font: NSFont, color: NSColor? = nil) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color ?? fg]
        if let lang = languageID { a[.languageIdentifier] = lang }
        return a
    }

    // MARK: blocks
    /// `onPart` hears each list item and table row of `markup` itself (not
    /// of blocks nested in it) with its offset into the returned string —
    /// the top-level render turns that into a line anchor.
    private func renderBlock(_ markup: Markup, onPart: ((Markup, Int) -> Void)? = nil) -> NSAttributedString {
        switch markup {
        case let h as Heading:      return heading(h)
        case let p as Paragraph:    return paragraphAroundDisplayMath(inlineChildren(p), spacingAfter: base * 0.6)
        case let l as UnorderedList: return list(l.listItems.map { $0 }, ordered: false, onItem: onPart)
        case let l as OrderedList:   return list(l.listItems.map { $0 }, ordered: true, onItem: onPart)
        case let c as CodeBlock:    return codeBlock(c.code)
        case let q as BlockQuote:   return blockQuote(q)
        case is ThematicBreak:      return thematicBreak()
        case let t as Table:        return table(t, onRow: onPart)
        default:
            // Fallback: render children (or the plain text).
            let s = NSMutableAttributedString()
            for c in markup.children { s.append(renderBlock(c)) }
            if s.length == 0 { return paragraph(NSAttributedString(string: verbatim(markup.format()),
                                                attributes: proseAttrs(serif(base))), spacingAfter: base * 0.5) }
            return s
        }
    }

    /// Headings: bold serif, tightened tracking at the large grades (big type
    /// needs less letter space), never hyphenated and always ragged — a broken
    /// or stretched heading reads as a typesetting accident.
    private func heading(_ h: Heading) -> NSAttributedString {
        let sizes: [CGFloat] = [base * 1.9, base * 1.5, base * 1.25, base * 1.1, base, base]
        let size = sizes[min(max(h.level, 1), 6) - 1]
        let font = serif(size, bold: true)
        var attrs = proseAttrs(font)
        if h.level <= 2 { attrs[.tracking] = -0.015 * size }
        let content = inlineChildren(h, overrideFont: font)
        let text = NSMutableAttributedString(attributedString:
            content.length > 0 ? content : NSAttributedString(string: h.plainText, attributes: attrs))
        if h.level <= 2, content.length > 0 {
            text.addAttribute(.tracking, value: -0.015 * size, range: NSRange(location: 0, length: text.length))
        }
        let ps = proseStyle(hyphenate: false)
        ps.alignment = .left
        ps.lineHeightMultiple = 1.15                 // large type needs less leading
        return paragraph(text, spacingBefore: h.level <= 2 ? base * 0.9 : base * 0.5,
                         spacingAfter: base * 0.375, style: ps)
    }

    /// `onItem` hears each item with its offset into the returned string.
    private func list(_ items: [ListItem], ordered: Bool,
                      onItem: ((ListItem, Int) -> Void)? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, item) in items.enumerated() {
            onItem?(item, out.length)
            let marker = ordered ? "\(i + 1). " : "•  "
            let ps = proseStyle()
            ps.headIndent = base * 1.375; ps.firstLineHeadIndent = base * 0.375
            ps.paragraphSpacing = base * 0.25
            let line = NSMutableAttributedString(string: marker, attributes: proseAttrs(serif(base), color: muted))
            for child in item.children { line.append(displayMathOnOwnLines(inlineOrBlock(child))) }
            line.append(NSAttributedString(string: "\n"))
            line.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: line.length))
            out.append(line)
        }
        out.append(NSAttributedString(string: "\n"))
        return out
    }

    private func codeBlock(_ text: String) -> NSAttributedString {
        // No hyphenation and no proportional leading: code is read by line, and
        // a hyphen inserted into an identifier would be a lie.
        let ps = NSMutableParagraphStyle()
        ps.usesDefaultHyphenation = false
        ps.lineHeightMultiple = 1.2
        ps.firstLineHeadIndent = base * 0.5; ps.headIndent = base * 0.5
        ps.paragraphSpacing = base * 0.6; ps.paragraphSpacingBefore = base * 0.25
        let shown = verbatim(text)
        let s = NSMutableAttributedString(string: shown.hasSuffix("\n") ? String(shown.dropLast()) : shown,
            attributes: [.font: mono, .foregroundColor: fg, .backgroundColor: codeBg, .paragraphStyle: ps])
        s.append(NSAttributedString(string: "\n\n"))
        return s
    }

    /// Blockquote: normal text colour with a vertical bar at the left edge —
    /// the conventional mark, and readable where the old dimmed-to-55% block
    /// was not. The bar is an NSTextTableBlock with only its `.minX` border
    /// drawn, TextKit's way of putting a rule beside a run of paragraphs. The
    /// inner paragraph styles are amended, not replaced, so spacing and
    /// hyphenation of the quoted blocks survive.
    private func blockQuote(_ q: BlockQuote) -> NSAttributedString {
        let inner = NSMutableAttributedString()
        for c in q.children { inner.append(renderBlock(c)) }
        guard inner.length > 0 else { return inner }
        let block = fullWidthBlock()
        block.setBorderColor(rule)
        block.setWidth(0, type: .absoluteValueType, for: .border)
        block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        block.setWidth(base * 0.75, type: .absoluteValueType, for: .padding, edge: .minX)
        let full = NSRange(location: 0, length: inner.length)
        inner.enumerateAttribute(.paragraphStyle, in: full) { value, range, _ in
            let ps = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? proseStyle()
            ps.textBlocks = [block]
            inner.addAttribute(.paragraphStyle, value: ps, range: range)
        }
        return inner
    }

    /// A 1pt rule across the column: a single full-width table block with only
    /// its top border drawn. The old version repeated `─` 60 times, which wraps
    /// onto a second line as soon as the pane is narrow.
    private func thematicBreak() -> NSAttributedString {
        let block = fullWidthBlock()
        block.setBorderColor(rule)
        block.setWidth(0, type: .absoluteValueType, for: .border)
        block.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
        let ps = NSMutableParagraphStyle()
        ps.textBlocks = [block]
        ps.paragraphSpacingBefore = base * 0.75; ps.paragraphSpacing = base * 0.75
        // A 1pt font keeps the carrier line itself invisible — only the border shows.
        return NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: ps])
    }

    /// One-cell, full-width table block — the carrier for the rules and bars
    /// above (TextKit has no border-on-a-paragraph attribute).
    private func fullWidthBlock() -> NSTextTableBlock {
        let t = NSTextTable()
        t.numberOfColumns = 1
        t.setContentWidth(100, type: .percentageValueType)
        return NSTextTableBlock(table: t, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
    }

    // MARK: tables (NSTextTable)
    /// `onRow` hears each body row with its offset into the returned string
    /// (the head row starts the table, which has its own anchor).
    private func table(_ t: Table, onRow: ((Table.Row, Int) -> Void)? = nil) -> NSAttributedString {
        var rows: [[Table.Cell]] = []
        var headerCells: [Table.Cell] = []
        for cell in t.head.cells { headerCells.append(cell) }
        rows.append(headerCells)
        let bodyRows: [Table.Row] = Array(t.body.rows)
        for row in bodyRows { rows.append(row.cells.map { $0 }) }
        let cols = rows.map(\.count).max() ?? 0
        guard cols > 0 else { return NSAttributedString() }

        let nsTable = NSTextTable()
        nsTable.numberOfColumns = cols
        nsTable.setContentWidth(100, type: .percentageValueType)

        let out = NSMutableAttributedString()
        for (r, cells) in rows.enumerated() {
            if r > 0 { onRow?(bodyRows[r - 1], out.length) }
            for c in 0..<cols {
                let block = NSTextTableBlock(table: nsTable, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setBorderColor(rule)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(base * 0.375, type: .absoluteValueType, for: .padding)
                // Honour the column alignment the author wrote (`|---:|` etc.);
                // `.natural` where the table left it open.
                // Never hyphenated: a hyphenated line in one cell makes AppKit
                // pile the row's remaining cells into the next column, one on
                // top of the other (NOTES 2026-11-12). A word too long for
                // its column breaks between two letters instead.
                let ps = proseStyle(hyphenate: false); ps.textBlocks = [block]
                ps.alignment = alignment(c < t.columnAlignments.count ? t.columnAlignments[c] : nil)
                let cellContent = c < cells.count ? inlineChildren(cells[c], overrideFont: tabularSerif(base)) : NSAttributedString(string: "")
                // A word joiner (zero width, no break) in the cell's font
                // leads every cell: a cell holding only a formula image
                // otherwise takes its line height from the image, and its
                // baseline sits above its neighbours'.
                let cellStr = NSMutableAttributedString(string: "\u{2060}", attributes: proseAttrs(tabularSerif(base)))
                cellStr.append(cellContent)
                if r == 0 {   // header row bold
                    cellStr.addAttribute(.font, value: tabularSerif(base, bold: true),
                                         range: NSRange(location: 0, length: cellStr.length))
                }
                cellStr.append(NSAttributedString(string: "\n"))
                cellStr.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: cellStr.length))
                if cellStr.length > 0, cellStr.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil {
                    cellStr.addAttribute(.foregroundColor, value: fg, range: NSRange(location: 0, length: cellStr.length))
                }
                out.append(cellStr)
            }
        }
        out.append(NSAttributedString(string: "\n"))
        return out
    }

    /// Markdown's per-column alignment → the paragraph alignment. An unset
    /// column stays `.natural` (left in a left-to-right script).
    private func alignment(_ a: Table.ColumnAlignment?) -> NSTextAlignment {
        switch a {
        case .some(.left):   return .left
        case .some(.center): return .center
        case .some(.right):  return .right
        case .none:          return .natural
        }
    }

    // MARK: inline
    /// Render a block's inline children into one attributed string, base serif.
    private func inlineChildren(_ markup: Markup, overrideFont: NSFont? = nil) -> NSAttributedString {
        let font = overrideFont ?? serif(base)
        let out = NSMutableAttributedString()
        for child in markup.children {
            out.append(inline(child, attrs: proseAttrs(font)))
        }
        return out
    }

    /// A child that may itself be a block (list item content) or inline.
    private func inlineOrBlock(_ markup: Markup) -> NSAttributedString {
        if markup is Paragraph { return inlineChildren(markup) }
        if markup is BlockContainer || markup is CodeBlock || markup is Table { return renderBlock(markup) }
        return inline(markup, attrs: proseAttrs(serif(base)))
    }

    private func inline(_ markup: Markup, attrs: [NSAttributedString.Key: Any]) -> NSAttributedString {
        switch markup {
        case let t as Markdown.Text:
            // Formula tokens only ever arrive here, inside a text run.
            if formulas.isEmpty { return prose(t.string, attrs: attrs) }
            let out = NSMutableAttributedString()
            for piece in splitMathTokens(t.string) {
                switch piece {
                case .text(let s): out.append(prose(s, attrs: attrs))
                case .formula(let i): out.append(formula(i, attrs: attrs))
                }
            }
            return out
        case is SoftBreak:
            lastChar = " "
            return NSAttributedString(string: " ", attributes: attrs)
        case is LineBreak:
            lastChar = nil
            return NSAttributedString(string: "\n", attributes: attrs)
        case let c as InlineCode:
            var a = attrs; a[.font] = mono; a[.foregroundColor] = code; a[.backgroundColor] = codeBg
            a[.languageIdentifier] = nil       // code is not prose — never hyphenate it
            let shown = verbatim(c.code)
            lastChar = shown.last
            return NSAttributedString(string: " \(shown) ", attributes: a)
        case let s as Strong:
            return children(s, attrs: withTrait(attrs, bold: true))
        case let e as Emphasis:
            return children(e, attrs: withTrait(attrs, italic: true))
        case let l as Link:
            var a = attrs; a[.foregroundColor] = link; a[.underlineStyle] = NSUnderlineStyle.single.rawValue
            if let dest = l.destination { a[.link] = dest }
            return children(l, attrs: a)
        case let img as Image:
            let alt = verbatim(img.plainText)
            return NSAttributedString(string: alt.isEmpty ? "🖼" : "🖼 \(alt)", attributes: attrs)
        default:
            return children(markup, attrs: attrs)
        }
    }

    /// A run of prose: the only place quotes/dashes/ellipses are converted —
    /// code spans, link destinations and image alt text never pass through
    /// here.
    private func prose(_ text: String, attrs: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let s = SmartPunctuation.apply(text, style: quoteStyle, previous: lastChar)
        if let l = s.last { lastChar = l }
        return NSAttributedString(string: s, attributes: attrs)
    }

    /// Text shown as written (code, alt text): a formula token that ended
    /// up in it — the extraction does not know every kind of code — gets
    /// its source back.
    private func verbatim(_ text: String) -> String {
        formulas.isEmpty ? text : restoreMathSource(text, formulas: formulas)
    }

    // MARK: formulas
    /// Formula `index` of the note at this place in the text:
    /// - typeset → its PDF as an image on the baseline, scaled from TeX's
    ///   type size to the font of `attrs` (so a formula in a heading is
    ///   heading-sized) and shrunk to `columnWidth` if wider; a display
    ///   formula is marked for `paragraphAroundDisplayMath`;
    /// - TeX refused it → its source in the code colour, TeX's message as
    ///   the tooltip;
    /// - not set yet → its source, and the formula is noted in `pending`.
    private func formula(_ index: Int, attrs: [NSAttributedString.Key: Any]) -> NSAttributedString {
        guard index < formulas.count else { return NSAttributedString(string: mathToken(index), attributes: attrs) }
        let f = formulas[index]
        lastChar = "x"   // a quote after a formula closes, like after a word
        let set = math?.cached(f, colorHex: mathColorHex)
        guard let set = set, let pdf = set.pdf, let image = NSImage(data: pdf) else {
            var a = attrs
            a[.font] = mono
            a[.languageIdentifier] = nil
            if let error = set?.error {
                a[.foregroundColor] = code
                a[.toolTip] = "TeX: \(error)"
                refused.append(RefusedFormula(formula: f, error: error))
            } else {
                pending.append(f)
            }
            return NSAttributedString(string: f.source, attributes: a)
        }
        let fontSize = (attrs[.font] as? NSFont)?.pointSize ?? base
        var scale = fontSize / CGFloat(mathDocumentFontSize) * mathScale
        if columnWidth > 0, CGFloat(set.width) * scale > columnWidth { scale = columnWidth / CGFloat(set.width) }
        let size = NSSize(width: CGFloat(set.width) * scale, height: CGFloat(set.height + set.depth) * scale)
        image.size = size
        let attachment = NSTextAttachment()
        attachment.image = image
        // Below the baseline by the formula's depth, so its own baseline
        // sits on the text's.
        attachment.bounds = NSRect(x: 0, y: -CGFloat(set.depth) * scale, width: size.width, height: size.height)
        let out = NSMutableAttributedString(attachment: attachment)
        var a = attrs
        if f.display { a[displayMathKey] = index }
        out.addAttributes(a, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// A paragraph whose inline content may hold display formulas: each one
    /// becomes a centred paragraph of its own, the text before and after it
    /// ordinary paragraphs. Without a display formula this is `paragraph`.
    private func paragraphAroundDisplayMath(_ content: NSAttributedString, spacingAfter: CGFloat) -> NSAttributedString {
        var displays: [NSRange] = []
        content.enumerateAttribute(displayMathKey, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            if value != nil { displays.append(range) }
        }
        guard !displays.isEmpty else { return paragraph(content, spacingAfter: spacingAfter) }
        let out = NSMutableAttributedString()
        var textStart = 0
        /// The text between two display formulas, as a paragraph that sits
        /// close to the formula it belongs with.
        func appendText(upTo end: Int, last: Bool) {
            let piece = trimmed(content.attributedSubstring(from: NSRange(location: textStart, length: end - textStart)))
            if piece.length > 0 { out.append(paragraph(piece, spacingAfter: last ? spacingAfter : base * 0.3)) }
        }
        for range in displays {
            appendText(upTo: range.location, last: false)
            let centred = proseStyle(hyphenate: false)
            centred.alignment = .center
            let isLast = range.upperBound == content.length
            out.append(paragraph(content.attributedSubstring(from: range),
                                 spacingAfter: isLast ? spacingAfter : base * 0.3, style: centred))
            textStart = range.upperBound
        }
        appendText(upTo: content.length, last: true)
        return out
    }

    /// The same content with every display formula on a line of its own, in
    /// place (a line break before and after, no new paragraph) — for list
    /// items, whose one paragraph style carries the item's indent.
    private func displayMathOnOwnLines(_ content: NSAttributedString) -> NSAttributedString {
        var displays: [NSRange] = []
        content.enumerateAttribute(displayMathKey, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            if value != nil { displays.append(range) }
        }
        guard !displays.isEmpty else { return content }
        let out = NSMutableAttributedString(attributedString: content)
        let lineBreak = NSAttributedString(string: "\u{2028}")
        for range in displays.reversed() {
            if range.upperBound < out.length { out.insert(lineBreak, at: range.upperBound) }
            if range.location > 0 { out.insert(lineBreak, at: range.location) }
        }
        return out
    }

    /// `s` without the spaces and line breaks at its ends.
    private func trimmed(_ s: NSAttributedString) -> NSAttributedString {
        let text = s.string as NSString
        let blank = CharacterSet.whitespacesAndNewlines
        var start = 0
        var end = text.length
        while start < end, let u = Unicode.Scalar(text.character(at: start)), blank.contains(u) { start += 1 }
        while end > start, let u = Unicode.Scalar(text.character(at: end - 1)), blank.contains(u) { end -= 1 }
        return s.attributedSubstring(from: NSRange(location: start, length: end - start))
    }

    private func children(_ markup: Markup, attrs: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for c in markup.children { out.append(inline(c, attrs: attrs)) }
        return out
    }

    private func withTrait(_ attrs: [NSAttributedString.Key: Any], bold: Bool = false, italic: Bool = false)
        -> [NSAttributedString.Key: Any] {
        var a = attrs
        if let f = attrs[.font] as? NSFont {
            let fm = NSFontManager.shared
            var nf = f
            if bold { nf = fm.convert(nf, toHaveTrait: .boldFontMask) }
            if italic { nf = fm.convert(nf, toHaveTrait: .italicFontMask) }
            a[.font] = nf
        }
        return a
    }

    // MARK: paragraph helper
    /// Wrap content as one paragraph. `style` defaults to the prose style
    /// (hyphenated, proportional leading, ragged right); headings pass their own.
    private func paragraph(_ content: NSAttributedString, spacingBefore: CGFloat = 0,
                           spacingAfter: CGFloat,
                           style: NSMutableParagraphStyle? = nil) -> NSAttributedString {
        let ps = style ?? proseStyle()
        ps.paragraphSpacing = spacingAfter; ps.paragraphSpacingBefore = spacingBefore
        let s = NSMutableAttributedString(attributedString: content)
        s.append(NSAttributedString(string: "\n"))
        s.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: s.length))
        return s
    }
}
