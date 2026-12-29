import XCTest
@testable import ConspectusCore

/// The FIFO control messages are spelled twice, in Swift (FIFOMessages.swift)
/// and as string literals in the bundled yazi plugin. A rename on one side
/// would leave the other writing a message nobody parses — silently, since an
/// unknown `@…` line is not a path either. These tests read the plugin source.
final class FIFOMessagesTests: XCTestCase {
    /// The messages the bundled plugin itself writes; the others come from
    /// outside the repo (user keymap, nvim helper, content search).
    private let pluginWrites: Set<String> = [
        focusPreviewSentinel, activateSentinel, yankPrefix, sortPrefix, listTopPrefix,
        parentColumnPrefix, selectedPrefix, restartRefusedPrefix, lazycvsPrefix,
    ]

    private func pluginSource() throws -> String {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: repo.appendingPathComponent("plugins/conspectus.yazi/main.lua"), encoding: .utf8)
    }

    /// Every `"@NAME` / `"@NAME:` string literal opening in the Lua source.
    private func luaMessageLiterals(_ lua: String) throws -> Set<String> {
        let re = try NSRegularExpression(pattern: #""(@[A-Z_]+:?)"#)
        let range = NSRange(lua.startIndex..., in: lua)
        return Set(re.matches(in: lua, range: range).compactMap { m in
            Range(m.range(at: 1), in: lua).map { String(lua[$0]) }
        })
    }

    func testEveryMessageThePluginWritesIsOneSwiftParses() throws {
        let literals = try luaMessageLiterals(pluginSource())
        XCTAssertFalse(literals.isEmpty, "no @-literals found — the pattern or the path is wrong")
        XCTAssertEqual(literals.subtracting(fifoControlMessages), [],
                       "the plugin writes messages FIFOMessages.swift does not know")
    }

    func testEveryMessageAttributedToThePluginIsWrittenByIt() throws {
        let literals = try luaMessageLiterals(pluginSource())
        XCTAssertEqual(pluginWrites.subtracting(literals), [],
                       "FIFOMessages.swift expects the plugin to write these, but it does not")
    }

    func testMessagesAreDistinctAndNeverAPath() {
        XCTAssertEqual(Set(fifoControlMessages).count, fifoControlMessages.count)
        for m in fifoControlMessages { XCTAssertTrue(m.hasPrefix("@"), m) }
        XCTAssertTrue(pluginWrites.isSubset(of: fifoControlMessages))
    }
}
