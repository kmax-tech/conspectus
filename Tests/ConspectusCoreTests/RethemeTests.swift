import XCTest
@testable import ConspectusCore

final class RethemeTests: XCTestCase {

    func testNoAnswerYet() {
        XCTAssertEqual(rethemeWaitSummary(pending: ["L"], refusals: [:]), "re-theming yazi…")
    }

    func testTasksOnly() {
        XCTAssertEqual(rethemeWaitSummary(pending: ["L"], refusals: ["L": "tasks"]),
                       "yazi re-theme waits for file tasks")
    }

    func testBothReasonsAcrossPanes() {
        XCTAssertEqual(rethemeWaitSummary(pending: ["L", "R"], refusals: ["L": "tasks", "R": "selection"]),
                       "yazi re-theme waits for file tasks and the selection to clear")
    }

    func testRefusalOfARelaunchedPaneIsIgnored() {
        // R already relaunched (no longer pending) — its old reason must not linger.
        XCTAssertEqual(rethemeWaitSummary(pending: ["L"], refusals: ["L": "selection", "R": "tasks"]),
                       "yazi re-theme waits for the selection to clear")
    }

    func testUnknownReasonShownVerbatim() {
        XCTAssertEqual(rethemeWaitSummary(pending: ["L"], refusals: ["L": "input"]),
                       "yazi re-theme waits for input")
    }

    // MARK: YaziRetheme — the wait for idle panes

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testBothPanesAreAskedTogetherAndArmTheRestartWindow() {
        var r = YaziRetheme()
        r.request(peers: ["L", "R"], now: t0)
        XCTAssertEqual(r.attempt(now: t0, secondPaneOpen: true), .ask(target: "*"))
        XCTAssertTrue(r.isRestartArmed(now: t0.addingTimeInterval(YaziRetheme.restartWindow - 1)))
        XCTAssertFalse(r.isRestartArmed(now: t0.addingTimeInterval(YaziRetheme.restartWindow)))
        XCTAssertEqual(r.barText, "re-theming yazi…")
    }

    func testClosedSplitDropsTheSecondPane() {
        var r = YaziRetheme()
        r.request(peers: ["L", "R"], now: t0)
        XCTAssertEqual(r.attempt(now: t0, secondPaneOpen: false), .ask(target: "L"))
        XCTAssertEqual(r.pending, ["L"])
    }

    func testTransientRefusalIsRememberedForTheBar() {
        var r = YaziRetheme()
        r.request(peers: ["L"], now: t0)
        _ = r.attempt(now: t0, secondPaneOpen: false)
        XCTAssertEqual(r.refused("L:tasks"), .waiting(peer: "L", reason: "tasks"))
        XCTAssertEqual(r.pending, ["L"])
        XCTAssertEqual(r.barText, "yazi re-theme waits for file tasks")
    }

    func testErrorRefusalDropsThePaneWithANote() {
        var r = YaziRetheme()
        r.request(peers: ["L", "R"], now: t0)
        XCTAssertEqual(r.refused("R:error"), .final(peer: "R"))
        XCTAssertEqual(r.pending, ["L"])
        XCTAssertEqual(r.barText, "theme reload failed — plugin could not read yazi's state; ⌘R to retry")
    }

    func testRefusalFromAPaneNotPendingOrMalformedChangesNothing() {
        var r = YaziRetheme()
        r.request(peers: ["L"], now: t0)
        let before = r
        XCTAssertEqual(r.refused("R:tasks"), .unexpected)
        XCTAssertEqual(r.refused("garbage"), .unexpected)
        XCTAssertEqual(r, before)
    }

    func testPastTheDeadlineTheAppGivesUpAndSaysSo() {
        var r = YaziRetheme()
        r.request(peers: ["L", "R"], now: t0)
        let late = t0.addingTimeInterval(YaziRetheme.timeout)
        XCTAssertEqual(r.attempt(now: late, secondPaneOpen: true), .gaveUp(stillBusy: ["L", "R"]))
        XCTAssertTrue(r.pending.isEmpty)
        XCTAssertEqual(r.barText, "theme changed — ⌘R re-themes yazi when you are ready")
        XCTAssertFalse(r.isRestartArmed(now: late), "a give-up must not arm the restart window")
    }

    func testLastRelaunchEndsTheReloadAndClearsTheNote() {
        var r = YaziRetheme()
        r.request(peers: ["L", "R"], now: t0)
        _ = r.refused("L:selection")
        XCTAssertFalse(r.relaunched("R"))
        XCTAssertTrue(r.relaunched("L"))
        XCTAssertNil(r.barText)
        XCTAssertEqual(r.attempt(now: t0, secondPaneOpen: true), .done)
    }

    func testANewRequestForgetsTheOldNoteAndRefusals() {
        var r = YaziRetheme()
        r.request(peers: ["L"], now: t0)
        _ = r.refused("L:error")
        r.request(peers: ["L"], now: t0)
        XCTAssertEqual(r.refusals, [:])
        XCTAssertEqual(r.barText, "re-theming yazi…")
    }
}
