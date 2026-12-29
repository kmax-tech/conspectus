import XCTest
@testable import ConspectusCore

final class EditorLineTests: XCTestCase {

    // MARK: @EDITOR_LINE message

    func testParseLineAndSource() {
        XCTAssertEqual(parseEditorLineMessage("12:/Users/max/note.md"),
                       EditorLine(line: 12, source: "/Users/max/note.md", pdf: nil))
    }

    func testParseWithPDF() {
        XCTAssertEqual(parseEditorLineMessage("7:/p/part1.tex\t/p/paper.pdf"),
                       EditorLine(line: 7, source: "/p/part1.tex", pdf: "/p/paper.pdf"))
    }

    func testParseSourceContainingColon() {
        // Only the FIRST colon separates the line; later ones belong to the path.
        XCTAssertEqual(parseEditorLineMessage("3:/tmp/a:b.tex"),
                       EditorLine(line: 3, source: "/tmp/a:b.tex", pdf: nil))
    }

    func testParseEmptyPDFIsNone() {
        XCTAssertEqual(parseEditorLineMessage("3:/a.tex\t"),
                       EditorLine(line: 3, source: "/a.tex", pdf: nil))
    }

    func testParseMalformedReturnsNil() {
        XCTAssertNil(parseEditorLineMessage(""))
        XCTAssertNil(parseEditorLineMessage("/Users/max/a.tex"))     // no line
        XCTAssertNil(parseEditorLineMessage("0:/a.tex"))             // lines are 1-based
        XCTAssertNil(parseEditorLineMessage("-4:/a.tex"))
        XCTAssertNil(parseEditorLineMessage("x:/a.tex"))
        XCTAssertNil(parseEditorLineMessage("3:a.tex"))              // relative source
        XCTAssertNil(parseEditorLineMessage("3:/a.tex\tpaper.pdf"))  // relative PDF
        XCTAssertNil(parseEditorLineMessage("3:\t/a.pdf"))           // PDF but no source
    }

    // MARK: synctex view

    /// What `synctex view -i 7:0:doc.tex -o doc.pdf` printed for a two-page
    /// document (SyncTeX command line utility 1.5, TeX Live 2024).
    private let oneRecord = """
        This is SyncTeX command line utility, version 1.5
        SyncTeX result begin
        Output:/tmp/doc.pdf
        Page:2
        x:173.646637
        y:134.764618
        h:133.768356
        v:136.701797
        W:343.711060
        H:8.855677
        before:
        offset:-1
        middle:
        after:
        SyncTeX result end
        """

    func testParseSyncTeXViewRecord() {
        XCTAssertEqual(parseSyncTeXView(oneRecord),
                       SyncTeXHit(page: 2, h: 133.768356, v: 136.701797, width: 343.711060, height: 8.855677))
    }

    func testParseSyncTeXViewTakesTheFirstOfSeveralRecords() {
        // A line past the end of the source yields several records.
        let several = """
            This is SyncTeX command line utility, version 1.5
            SyncTeX result begin
            Output:/tmp/doc.pdf
            Page:2
            x:133.768356
            y:702.635132
            h:133.768356
            v:702.635132
            W:343.711060
            H:6.420366
            before:
            offset:-1
            middle:
            after:
            Output:/tmp/doc.pdf
            Page:3
            x:1.0
            y:2.0
            h:3.0
            v:4.0
            W:5.0
            H:0.000000
            before:
            SyncTeX result end
            """
        XCTAssertEqual(parseSyncTeXView(several),
                       SyncTeXHit(page: 2, h: 133.768356, v: 702.635132, width: 343.711060, height: 6.420366))
    }

    func testParseSyncTeXViewWithoutResultIsNil() {
        // A source the PDF was not built from: a warning, exit status 0, no record.
        XCTAssertNil(parseSyncTeXView("""
            This is SyncTeX command line utility, version 1.5
            SyncTeX Warning: No tag for /tmp/other.tex
            """))
        // A PDF without SyncTeX data: the banner only.
        XCTAssertNil(parseSyncTeXView("This is SyncTeX command line utility, version 1.5\n"))
        XCTAssertNil(parseSyncTeXView(""))
    }

    func testParseSyncTeXViewIncompleteRecordIsNil() {
        XCTAssertNil(parseSyncTeXView("SyncTeX result begin\nOutput:/a.pdf\nPage:1\nh:1.0\nv:2.0\nSyncTeX result end\n"))
    }

    func testSyncTeXRectFlipsTheVerticalAxis() {
        // SyncTeX counts v from the top of the page, PDFKit y from the bottom.
        let hit = SyncTeXHit(page: 1, h: 100, v: 200, width: 300, height: 10)
        let r = hit.rect(pageHeight: 792)
        XCTAssertEqual(r.x, 100)
        XCTAssertEqual(r.y, 592)
        XCTAssertEqual(r.width, 300)
        XCTAssertEqual(r.height, 10)
    }

    // MARK: source → PDF

    func testSiblingPDF() {
        XCTAssertEqual(siblingPDF(ofSource: "/p/paper.tex"), "/p/paper.pdf")
        XCTAssertEqual(siblingPDF(ofSource: "/p/v1.2/part.tex"), "/p/v1.2/part.pdf")
    }

    func testIsTeXSource() {
        XCTAssertTrue(isTeXSource("/p/paper.tex"))
        XCTAssertTrue(isTeXSource("/p/PAPER.TEX"))
        XCTAssertFalse(isTeXSource("/p/note.md"))
        XCTAssertFalse(isTeXSource("/p/refs.bib"))
    }

    // MARK: line → rendered offset

    func testAnchorOffsetPicksTheBlockTheLineLiesIn() {
        let anchors = [LineAnchor(line: 5, offset: 0), LineAnchor(line: 9, offset: 40), LineAnchor(line: 20, offset: 90)]
        XCTAssertEqual(anchorOffset(forLine: 9, in: anchors), 40)    // the block's first line
        XCTAssertEqual(anchorOffset(forLine: 15, in: anchors), 40)   // inside the block
        XCTAssertEqual(anchorOffset(forLine: 19, in: anchors), 40)
        XCTAssertEqual(anchorOffset(forLine: 20, in: anchors), 90)
        XCTAssertEqual(anchorOffset(forLine: 999, in: anchors), 90)  // past the last block
    }

    func testAnchorOffsetAboveTheFirstAnchorIsTheFirst() {
        // Frontmatter lines sit above the first rendered block.
        XCTAssertEqual(anchorOffset(forLine: 2, in: [LineAnchor(line: 5, offset: 0), LineAnchor(line: 9, offset: 40)]), 0)
    }

    func testAnchorOffsetWithoutAnchorsIsNil() {
        XCTAssertNil(anchorOffset(forLine: 3, in: []))
    }

    // MARK: line → offset in a source listing

    func testUTF16OffsetOfLine() {
        let text = "ab\ncde\n\nf"
        XCTAssertEqual(utf16OffsetOfLine(1, in: text), 0)
        XCTAssertEqual(utf16OffsetOfLine(2, in: text), 3)
        XCTAssertEqual(utf16OffsetOfLine(3, in: text), 7)   // the empty line
        XCTAssertEqual(utf16OffsetOfLine(4, in: text), 8)
    }

    func testUTF16OffsetOfLineCountsUTF16Units() {
        // "𝑥" is two UTF-16 units — NSTextView ranges count those.
        XCTAssertEqual(utf16OffsetOfLine(2, in: "𝑥\ny"), 3)
    }

    func testUTF16OffsetOfLineClampsToTheText() {
        XCTAssertEqual(utf16OffsetOfLine(9, in: "ab\ncde"), 3)     // past the end → last line
        XCTAssertEqual(utf16OffsetOfLine(9, in: "ab\ncde\n"), 3)   // a trailing newline opens no line
        XCTAssertEqual(utf16OffsetOfLine(0, in: "ab\ncde"), 0)
        XCTAssertEqual(utf16OffsetOfLine(1, in: ""), 0)
    }
}
