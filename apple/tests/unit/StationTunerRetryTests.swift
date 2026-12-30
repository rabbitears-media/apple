import Foundation
import XCTest

@testable import RabbitEarsKit

extension StationTunerTests {
    /// Each failed ask waits twice as long as the last; after the last retry the error stays up, until the
    /// app comes back to the foreground.
    func testATuneInTheServerKeepsFailingBacksOffThenStops() async throws {
        answers = [(.badGateway, "<html>502 Bad Gateway</html>")]
        wakesPassing = 7
        await player.tune(tuner)
        try await until { asks == 7 && tuner.wakeAt == nil }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asks, 7)
        XCTAssertEqual(slept.map { $0.timeIntervalSinceNow.rounded() }, [5, 10, 20, 40, 80, 160])
        XCTAssertNotNil(player.error)
        answers = [tuned()]
        tuner.resume()
        try await until { asks == 8 && !output.loaded.isEmpty }
        XCTAssertNil(player.error)
    }
}
