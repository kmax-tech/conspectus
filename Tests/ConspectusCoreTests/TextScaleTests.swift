import XCTest
@testable import ConspectusCore

final class TextScaleTests: XCTestCase {

    func testStandardIsUnscaled() {
        XCTAssertEqual(TextScale.standard.percent, 100)
        XCTAssertEqual(TextScale.standard.factor, 1.0)
    }

    func testStepsAreTenPercentOfTheConfiguredSize() {
        XCTAssertEqual(TextScale.standard.larger.percent, 110)
        XCTAssertEqual(TextScale.standard.larger.factor, 1.1)
        XCTAssertEqual(TextScale.standard.smaller.percent, 90)
        XCTAssertEqual(TextScale(steps: 5).factor, 1.5)
    }

    func testUpAndDownReturnExactlyToStandard() {
        // The reason for counting steps instead of multiplying a factor.
        var s = TextScale.standard
        for _ in 0..<7 { s = s.larger }
        for _ in 0..<7 { s = s.smaller }
        XCTAssertEqual(s, TextScale.standard)
        XCTAssertEqual(s.factor, 1.0)
    }

    func testStopsAtTheLimits() {
        let largest = TextScale(steps: TextScale.maxSteps)
        XCTAssertEqual(largest.percent, 300)
        XCTAssertEqual(largest.larger, largest)
        let smallest = TextScale(steps: TextScale.minSteps)
        XCTAssertEqual(smallest.percent, 50)
        XCTAssertEqual(smallest.smaller, smallest)
    }

    func testOutOfRangeStepsClamp() {
        XCTAssertEqual(TextScale(steps: 99), TextScale(steps: TextScale.maxSteps))
        XCTAssertEqual(TextScale(steps: -99), TextScale(steps: TextScale.minSteps))
    }
}
