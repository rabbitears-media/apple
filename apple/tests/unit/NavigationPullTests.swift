import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class NavigationPullTests: XCTestCase {
    func testAPullCatchesUpThenReadsTheLibrariesAgain() async throws {
        let app = try SyncedApp { try $0.library(1, "tv") }
        defer { app.remove() }
        _ = try await app.synced()
        try await until { app.model.librarySections == [.tv] }
        app.routes.respond = { sent in
            sent.path == "/sync/changes"
                ? (
                    .ok,
                    SyncFixture.diff(
                        version: 2,
                        tables: [.init("library", #"["id","name","kind"]"#, #"[["\#(UID.n(2))","M","music"]]"#)])
                )
                : nil
        }
        var reloaded = false
        await app.model.pull { reloaded = true }
        XCTAssertTrue(reloaded)
        XCTAssertEqual(app.model.librarySections, [.tv, .music])
    }
}
