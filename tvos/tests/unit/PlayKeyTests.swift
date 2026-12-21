import XCTest

@testable import RabbitEarsKit

@MainActor
final class PlayKeyTests: XCTestCase {
    private var clock = ContinuousClock.now
    private var key: PlayKey!

    override func setUp() async throws {
        key = PlayKey(now: { self.clock })
    }

    func testWithNothingFocusedTheTransportKeepsPlayPause() {
        XCTAssertFalse(key.take(.toggle))
        XCTAssertFalse(key.take(.play))
    }

    func testTheFocusedPlayControlTakesPlayPauseButNotTheQueue() {
        var plays = 0
        key.focus(UUID(), { plays += 1 })
        XCTAssertTrue(key.take(.toggle))
        XCTAssertEqual(plays, 1)
        clock += .seconds(1)
        XCTAssertTrue(key.take(.pause))
        XCTAssertEqual(plays, 2)
        XCTAssertFalse(key.take(.next))
        XCTAssertFalse(key.take(.stop))
        XCTAssertEqual(plays, 2)
    }

    func testLosingFocusLeavesTheControlThatTookItSince() {
        let (first, second) = (UUID(), UUID())
        var played: [String] = []
        key.focus(first, { played.append("first") })
        key.focus(second, { played.append("second") })
        key.focus(first, nil)
        XCTAssertTrue(key.take(.toggle))
        XCTAssertEqual(played, ["second"])
        key.focus(second, nil)
        XCTAssertFalse(key.take(.toggle))
    }

    func testOnePressArrivingBothWaysActsOnce() {
        var plays = 0
        key.press { plays += 1 }
        clock += .milliseconds(100)
        key.press { plays += 1 }
        XCTAssertEqual(plays, 1)
        clock += .milliseconds(300)
        key.press { plays += 1 }
        XCTAssertEqual(plays, 2)
    }

    func testAPlayerOverTheControlKeepsPlayPauseForItself() {
        var plays = 0
        let player = UUID()
        key.focus(UUID(), { plays += 1 })
        key.cover(player, true)
        XCTAssertFalse(key.take(.toggle), "the control behind the player took Play/Pause")
        key.cover(player, false)
        XCTAssertTrue(key.take(.toggle))
        XCTAssertEqual(plays, 1)
    }
}
