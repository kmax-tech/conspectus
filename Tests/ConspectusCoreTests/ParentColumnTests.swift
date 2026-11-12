import XCTest
@testable import ConspectusCore

final class ParentColumnTests: XCTestCase {

    func testParseReport() {
        XCTAssertEqual(parseParentColumnReport("L:0:20:100"),
                       ParentColumnReport(peer: "L", x: 0, width: 20, area: 100))
        XCTAssertEqual(parseParentColumnReport("R:1:12:60")?.edge, 13)
    }

    func testParseMalformedReturnsNil() {
        XCTAssertNil(parseParentColumnReport(""))
        XCTAssertNil(parseParentColumnReport("L:0:20"))            // a field short
        XCTAssertNil(parseParentColumnReport("L:0:20:100:5"))      // a field too many
        XCTAssertNil(parseParentColumnReport("X:0:20:100"))        // unknown pane
        XCTAssertNil(parseParentColumnReport("L:0:abc:100"))       // not a number
        XCTAssertNil(parseParentColumnReport("L:-1:20:100"))       // negative start
        XCTAssertNil(parseParentColumnReport("L:0:120:100"))       // wider than the area
        XCTAssertNil(parseParentColumnReport("L:0:0:0"))           // no area
    }

    func testDragLandsOnTheNearestCellBoundary() {
        // 8.4 pt cells: 250 pt is 29.76 cells → boundary 30.
        XCTAssertEqual(parentColumnWidth(forDragTo: 250, cellWidth: 8.4, columnStart: 0, area: 100), 30)
        XCTAssertEqual(parentColumnWidth(forDragTo: 255, cellWidth: 8.4, columnStart: 0, area: 100), 30)
        XCTAssertEqual(parentColumnWidth(forDragTo: 257, cellWidth: 8.4, columnStart: 0, area: 100), 31)
    }

    func testDragSubtractsTheColumnStart() {
        XCTAssertEqual(parentColumnWidth(forDragTo: 300, cellWidth: 10, columnStart: 2, area: 100), 28)
    }

    func testDragStopsAtTheLimits() {
        XCTAssertEqual(parentColumnWidth(forDragTo: 0, cellWidth: 10, columnStart: 0, area: 100),
                       parentColumnMinWidth)
        XCTAssertEqual(parentColumnWidth(forDragTo: -50, cellWidth: 10, columnStart: 0, area: 100),
                       parentColumnMinWidth)
        XCTAssertEqual(parentColumnWidth(forDragTo: 2000, cellWidth: 10, columnStart: 0, area: 100),
                       100 - parentColumnMinRest)
    }

    func testNarrowAreaKeepsTheMinimumWidth() {
        XCTAssertEqual(parentColumnWidth(forDragTo: 200, cellWidth: 10, columnStart: 0, area: 20),
                       parentColumnMinWidth)
    }
}
