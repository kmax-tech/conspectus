import XCTest
@testable import ConspectusCore

final class NoteFollowTests: XCTestCase {
    func testResolvedNoteBecomesActiveAndIsPushedOnce() {
        var f = NoteFollow()
        f.resolved(pdf: "/p/a.pdf", note: "/n/a.md", pinned: false)
        XCTAssertEqual(f.active, CompanionNote(pdf: "/p/a.pdf", note: "/n/a.md"))
        XCTAssertEqual(f.nextAutoPush(), "/n/a.md")
        XCTAssertNil(f.nextAutoPush(), "re-hovering the same PDF sends nothing")
        XCTAssertTrue(f.isLatestPush("/n/a.md"))
    }

    func testPdfWithoutNoteHasNothingToPush() {
        var f = NoteFollow()
        f.resolved(pdf: "/p/a.pdf", note: nil, pinned: true)
        XCTAssertNil(f.active)
        XCTAssertNil(f.nextAutoPush())
    }

    func testAFreshEditorGetsTheActiveNoteAgain() {
        var f = NoteFollow()
        f.resolved(pdf: "/p/a.pdf", note: "/n/a.md", pinned: false)
        _ = f.nextAutoPush()
        f.editorOpened()
        XCTAssertEqual(f.nextAutoPush(), "/n/a.md")
    }

    func testSweepCoversEveryEarlierAutoPushButTheDeliveredOne() {
        var f = NoteFollow()
        for name in ["a", "b", "c"] {
            f.resolved(pdf: "/p/\(name).pdf", note: "/n/\(name).md", pinned: false)
            _ = f.nextAutoPush()
        }
        XCTAssertEqual(f.staleAutoBuffers(delivering: "/n/c.md"), ["/n/a.md", "/n/b.md"])
        XCTAssertFalse(f.isLatestPush("/n/a.md"), "an older delivery gives up")
    }

    func testPreviewMovingElsewhereDropsTheNote() {
        var f = NoteFollow()
        f.resolved(pdf: "/p/a.pdf", note: "/n/a.md", pinned: false)
        XCTAssertFalse(f.previewMoved(to: "/p/a.pdf"), "the same PDF keeps its note")
        XCTAssertNotNil(f.active)
        XCTAssertTrue(f.previewMoved(to: nil), "a folder or the ⌘L page ends it")
        XCTAssertNil(f.active)
        XCTAssertFalse(f.previewMoved(to: "/p/b.pdf"), "nothing left to drop")
    }

    func testEchoGuardMapsOnlyTheActiveNoteBackToItsPdf() {
        var f = NoteFollow()
        f.resolved(pdf: "/p/a.pdf", note: "/n/a.md", pinned: false)
        XCTAssertEqual(f.pdf(forEditorFile: "/n/a.md"), "/p/a.pdf")
        XCTAssertNil(f.pdf(forEditorFile: "/n/other.md"))
    }
}
