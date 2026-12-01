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

final class WordJumpTests: XCTestCase {
    func testLegacyEncodingIsEscLetter() {
        XCTAssertEqual(wordJumpSequence(.backward, kittyKeyboard: false), "\u{1b}b")
        XCTAssertEqual(wordJumpSequence(.forward, kittyKeyboard: false), "\u{1b}f")
    }

    func testKittyEncodingIsCsiU() {
        // same bytes SwiftTerm sends for ⌥B / ⌥F with the protocol on
        XCTAssertEqual(wordJumpSequence(.backward, kittyKeyboard: true), "\u{1b}[98;3u")
        XCTAssertEqual(wordJumpSequence(.forward, kittyKeyboard: true), "\u{1b}[102;3u")
    }
}
