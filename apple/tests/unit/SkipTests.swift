import XCTest

@testable import RabbitEarsKit

final class SkipTests: XCTestCase {
    func testAProfileTheServerNamedNoAmountsForSkipsTenEachWay() {
        var profile = Fixtures.decode(Fixtures.kid, as: Account.self)
        profile.skipForwardSeconds = nil
        profile.skipBackSeconds = nil
        XCTAssertEqual([profile.skipForward, profile.skipBack], [._10, ._10])
        profile.skipBackSeconds = ._60
        XCTAssertEqual([profile.skipForward, profile.skipBack], [._10, ._60])
    }

    func testEachAmountIsNamedForItsDirection() {
        XCTAssertEqual(SkipSeconds.allCases.map(\.label), ["10 seconds", "20 seconds", "30 seconds", "60 seconds"])
        XCTAssertEqual(SkipSeconds._20.control(forward: false), "Back 20 seconds")
        XCTAssertEqual(SkipSeconds._60.control(forward: true), "Forward 60 seconds")
    }

    func testSkippingForwardTurnsClockwiseAndBackCounterclockwise() {
        XCTAssertEqual(SkipGlyph.icon(forward: true), .rotateCw)
        XCTAssertEqual(SkipGlyph.icon(forward: false), .rotateCcw)
    }
}
