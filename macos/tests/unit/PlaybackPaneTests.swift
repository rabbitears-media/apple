import XCTest

@testable import RabbitEarsKit

/// Settings' Playback pane, as it asks the server.
@MainActor
extension ProfileViewsTests {
    func testPlaybackAsksForTrackLanguagesOncePerVisit() async throws {
        try await model.choose(model.profiles[0])
        try await show(PreferencesView(pane: .playback), height: 900)
        XCTAssertEqual(transport.paths(.get).filter { $0 == "/track-languages" }, ["/track-languages"])
    }
}
