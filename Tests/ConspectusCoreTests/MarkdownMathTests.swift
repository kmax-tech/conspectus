import XCTest
@testable import ConspectusCore

final class MarkdownMathTests: XCTestCase {
    private func tok(_ i: Int) -> String { mathToken(i) }
    private func inline(_ tex: String) -> MathFormula { MathFormula(tex: tex, display: false) }
    private func display(_ tex: String) -> MathFormula { MathFormula(tex: tex, display: true) }

    // MARK: extractMath — what is a formula

    func testInlineFormula() {
        let e = extractMath("Let $a_1 + b_2$ be given.")
        XCTAssertEqual(e.text, "Let \(tok(0)) be given.")
        XCTAssertEqual(e.formulas, [inline("a_1 + b_2")])
    }

    func testFormulasTheMarkdownParserWouldMangle() {
        // Read as markdown, the two asterisks would be emphasis and `\{`
        // would lose its backslash.
        let e = extractMath("$x^*$ and $y^*$, the set $\\{1, 2\\}$")
        XCTAssertEqual(e.text, "\(tok(0)) and \(tok(1)), the set \(tok(2))")
        XCTAssertEqual(e.formulas, [inline("x^*"), inline("y^*"), inline("\\{1, 2\\}")])
    }

    func testDollarAmountsStayText() {
        for text in ["It costs $20,000 and $30,000.", "from $5 to $6", "a $ b $ c", "only one $x here",
                     // The third dollar sign has a non-space before it — still no formula.
                     "prices like $20,000 and $30,000\nstay text, `$HOME` too"] {
            let e = extractMath(text)
            XCTAssertEqual(e.text, text)
            XCTAssertEqual(e.formulas, [], text)
        }
    }

    func testClosingDollarMustNotPrecedeADigit() {
        let e = extractMath("$x$5")
        XCTAssertEqual(e.text, "$x$5")
        XCTAssertEqual(e.formulas, [])
    }

    func testEscapedDollarIsText() {
        let e = extractMath("pay \\$5 or \\$6$ and $a\\$b$")
        XCTAssertEqual(e.text, "pay \\$5 or \\$6$ and \(tok(0))")
        XCTAssertEqual(e.formulas, [inline("a\\$b")])
    }

    func testDisplayFormulaOnOneLine() {
        let e = extractMath("$$E = mc^2$$")
        XCTAssertEqual(e.text, tok(0))
        XCTAssertEqual(e.formulas, [display("E = mc^2")])
    }

    func testDisplayFormulaOverSeveralLines() {
        let e = extractMath("Before\n$$\n\\sum_i x_i\n= 1\n$$\nAfter")
        XCTAssertEqual(e.text, "Before\n\(tok(0))\nAfter")
        XCTAssertEqual(e.formulas, [display("\\sum_i x_i = 1")])
    }

    func testBlankLineEndsAFormula() {
        for text in ["$$\nx\n\ny\n$$", "see $a +\n\nb$ ok"] {
            let e = extractMath(text)
            XCTAssertEqual(e.text, text)
            XCTAssertEqual(e.formulas, [], text)
        }
    }

    func testEmptyDisplayStaysText() {
        XCTAssertEqual(extractMath("$$$$").formulas, [])
        XCTAssertEqual(extractMath("$$$$").text, "$$$$")
    }

    func testInlineFormulaOverALineBreak() {
        let e = extractMath("see $a +\nb$ ok")
        XCTAssertEqual(e.text, "see \(tok(0)) ok")
        XCTAssertEqual(e.formulas, [inline("a + b")])
    }

    // MARK: extractMath — code is left alone

    func testInlineCodeIsLeftAlone() {
        let e = extractMath("`$x$` and ``a ` $y$`` but $z$")
        XCTAssertEqual(e.text, "`$x$` and ``a ` $y$`` but \(tok(0))")
        XCTAssertEqual(e.formulas, [inline("z")])
    }

    func testFencedCodeIsLeftAlone() {
        let text = "```sh\necho $HOME $PATH\n```\n~~~\n$a$\n~~~\n$b$"
        let e = extractMath(text)
        XCTAssertEqual(e.text, "```sh\necho $HOME $PATH\n```\n~~~\n$a$\n~~~\n\(tok(0))")
        XCTAssertEqual(e.formulas, [inline("b")])
    }

    func testFenceClosesOnlyWithItsOwnMark() {
        // The ~~~ inside a ``` block is content, not a close.
        let e = extractMath("```\n~~~\n$a$\n```\n$b$")
        XCTAssertEqual(e.formulas, [inline("b")])
    }

    func testUnclosedBacktickIsText() {
        let e = extractMath("a ` b $x$")
        XCTAssertEqual(e.text, "a ` b \(tok(0))")
        XCTAssertEqual(e.formulas, [inline("x")])
    }

    // MARK: extractMath — blockquotes and lines

    func testFormulaInABlockquoteLosesTheQuoteMarks() {
        let e = extractMath("> $$\n> a +\n> b\n> $$\n> after")
        XCTAssertEqual(e.text, "> \(tok(0))\n> after")
        XCTAssertEqual(e.formulas, [display("a + b")])
    }

    func testGreaterThanAtALineStartIsKeptOutsideABlockquote() {
        let e = extractMath("$$\na\n> b\n$$")
        XCTAssertEqual(e.formulas, [display("a > b")])
    }

    func testSourceLinesWithoutFormulasAreTheLinesThemselves() {
        let e = extractMath("a\nb\n\nc")
        XCTAssertEqual(e.sourceLines, [1, 2, 3, 4])
    }

    func testSourceLinesSkipTheLinesAFormulaCollapsed() {
        // Line 2 of the text holds the token of the formula on lines 2–5;
        // "After" is line 3 of the text and line 6 of the note.
        let e = extractMath("Before\n$$\n\\sum_i x_i\n= 1\n$$\nAfter\nEnd")
        XCTAssertEqual(e.sourceLines, [1, 2, 6, 7])
        XCTAssertEqual(e.sourceLine(ofTextLine: 3), 6)
        XCTAssertEqual(e.sourceLine(ofTextLine: 99), 7)   // past the end → last
        XCTAssertEqual(e.sourceLine(ofTextLine: 0), 1)
    }

    func testTextWithTheTokenCharactersIsLeftUnchanged() {
        let text = "odd \u{E000}3\u{E001} and $x$\nline"
        let e = extractMath(text)
        XCTAssertEqual(e.text, text)
        XCTAssertEqual(e.formulas, [])
        XCTAssertEqual(e.sourceLines, [1, 2])
    }

    // MARK: tokens

    func testSplitMathTokens() {
        XCTAssertEqual(splitMathTokens("a \(tok(0)) b\(tok(12))"), [.text("a "), .formula(0), .text(" b"), .formula(12)])
        XCTAssertEqual(splitMathTokens("plain"), [.text("plain")])
        XCTAssertEqual(splitMathTokens(""), [])
        XCTAssertEqual(splitMathTokens(tok(3)), [.formula(3)])
    }

    func testSplitMathTokensKeepsABrokenTokenAsText() {
        XCTAssertEqual(splitMathTokens("a\u{E000}b"), [.text("a\u{E000}b")])
        XCTAssertEqual(splitMathTokens("a\u{E000}12"), [.text("a\u{E000}12")])
    }

    func testRestoreMathSource() {
        let formulas = [inline("x"), display("y")]
        XCTAssertEqual(restoreMathSource("a \(tok(0)) b \(tok(1))", formulas: formulas), "a $x$ b $$y$$")
        // An index without a formula keeps its token rather than vanish.
        XCTAssertEqual(restoreMathSource(tok(7), formulas: formulas), tok(7))
    }

    // MARK: the TeX document

    func testMathDocument() {
        let doc = mathDocument([inline("a_1"), display("\\sum x % all")], colorHex: "4c4f69")
        XCTAssertTrue(doc.hasPrefix("\\documentclass[10pt]{article}\n"))
        XCTAssertTrue(doc.contains("\\usepackage[T1]{fontenc}\n\\usepackage{lmodern}\n"))
        XCTAssertTrue(doc.contains("\\usepackage[active,tightpage,lyx]{preview}\n"))
        // The colour inside each environment (outside, preview discards it);
        // the closing $ on its own line: the % comments out only its own line.
        // In an \mbox, so TeX cannot break a long formula over two lines.
        XCTAssertTrue(doc.contains("\\begin{preview}\\color[HTML]{4C4F69}\\mbox{$a_1\n$}\\end{preview}\n"))
        XCTAssertTrue(doc.contains(
            "\\begin{preview}\\color[HTML]{4C4F69}\\mbox{$\\displaystyle \\sum x % all\n$}\\end{preview}\n"))
        XCTAssertFalse(doc.contains("\\begin{document}\n\\color"))
        XCTAssertTrue(doc.hasSuffix("\\end{document}\n"))
    }

    // MARK: the log

    /// From the log of a five-formula run (pdfTeX 1.40.26, TeX Live 2024);
    /// formula 3 used an undefined macro.
    private let log = """
        Preview: Fontsize 10pt
        Preview: Tightpage 0 0 0 0
        Preview: Snippet 1 455111 98303 2016670
        [1{/usr/local/texlive/2024/texmf-var/fonts/map/pdftex/updmap/pdftex.map}]
        Preview: Snippet 2 1082257 838772 2104102
        [2]
        ! Undefined control sequence.
        <recently read> \\undefinedmacro
        l.9 \\begin{preview}$\\undefinedmacro
        ! Missing $ inserted.
        Preview: Snippet 3 422343 54613 1503227
        [3]
        Preview: Snippet 4 1146889 819210 3165659
        [4]
        """

    func testParsePreviewLog() {
        let s = parsePreviewLog(log)
        XCTAssertEqual(s.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(s.map(\.page), [0, 1, 2, 3])
        // 455111 sp = 6.9444 TeX pt = 6.9185 PDF pt
        XCTAssertEqual(s[0].height, 6.9185, accuracy: 0.0001)
        XCTAssertEqual(s[0].depth, 1.4944, accuracy: 0.0001)
        XCTAssertEqual(s[0].width, 30.6570, accuracy: 0.0001)
    }

    func testParsePreviewLogAssignsAnErrorToTheFormulaAfterIt() {
        let s = parsePreviewLog(log)
        XCTAssertEqual(s.map(\.error), [nil, nil, "Undefined control sequence.", nil])   // the first of its errors
    }

    func testParsePreviewLogWithAMissingSnippetKeepsPageOrder() {
        // TeX gave up on formula 2: formula 3 is on the second page.
        let s = parsePreviewLog("Preview: Snippet 1 10 0 10\nPreview: Snippet 3 10 0 10\n")
        XCTAssertEqual(s.map(\.number), [1, 3])
        XCTAssertEqual(s.map(\.page), [0, 1])
    }

    func testParsePreviewLogWithoutSnippets() {
        XCTAssertEqual(parsePreviewLog("! Emergency stop.\n"), [])
        XCTAssertEqual(parsePreviewLog(""), [])
    }

    // MARK: cache key

    func testMathCacheKeyCoversEverythingThatChangesTheLook() {
        let base = mathCacheKey(inline("x^2"), colorHex: "4c4f69")
        XCTAssertEqual(base.count, 32)
        XCTAssertEqual(base, mathCacheKey(inline("x^2"), colorHex: "4C4F69"))   // case of the hex is not a look
        XCTAssertNotEqual(base, mathCacheKey(inline("x^3"), colorHex: "4c4f69"))
        XCTAssertNotEqual(base, mathCacheKey(display("x^2"), colorHex: "4c4f69"))
        XCTAssertNotEqual(base, mathCacheKey(inline("x^2"), colorHex: "cdd6f4"))
    }
}
