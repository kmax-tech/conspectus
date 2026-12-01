import XCTest
@testable import ConspectusCore

final class MetaKeyTests: XCTestCase {
    func testLetterGetsEscPrefix() {
        XCTAssertEqual(metaKeySequence(charactersIgnoringModifiers: "b"), "\u{1b}b")
        XCTAssertEqual(metaKeySequence(charactersIgnoringModifiers: "f"), "\u{1b}f")
    }

    func testShiftedLetterKeepsCase() {
        XCTAssertEqual(metaKeySequence(charactersIgnoringModifiers: "B"), "\u{1b}B")
    }

    func testControlCharacterLikeBackspace() {
        // ⌥⌫ → ESC DEL, the shells' backward-kill-word
        XCTAssertEqual(metaKeySequence(charactersIgnoringModifiers: "\u{7f}"), "\u{1b}\u{7f}")
    }

    func testFunctionKeysAreLeftToSwiftTerm() {
        let left = String(UnicodeScalar(0xF702)!)   // NSLeftArrowFunctionKey
        XCTAssertNil(metaKeySequence(charactersIgnoringModifiers: left))
        let f1 = String(UnicodeScalar(0xF704)!)     // NSF1FunctionKey
        XCTAssertNil(metaKeySequence(charactersIgnoringModifiers: f1))
    }

    func testEmptyAndMultiCharacterInput() {
        XCTAssertNil(metaKeySequence(charactersIgnoringModifiers: ""))
        XCTAssertNil(metaKeySequence(charactersIgnoringModifiers: "ab"))
    }
}
