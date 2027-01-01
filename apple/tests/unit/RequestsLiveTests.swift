import Foundation
import RabbitEarsAPI
import Synchronization
import XCTest

@testable import RabbitEarsKit

/// What the server's events do to Requests: a household event reads Me again, a request event its screens.
@MainActor
final class RequestsLiveTests: XCTestCase {
    var app: RequestsApp!

    override func setUp() async throws { app = try await RequestsApp() }
    override func tearDown() { app.remove() }

    /// Answers the first poll with a cursor, the second with `event`, and any after with a signed-out device, which
    /// ends the follow.
    private func serve(_ event: String) {
        let polls = Mutex(0)
        app.routes.respond = { @Sendable sent in
            guard sent.path == "/events" else { return nil }
            switch polls.withLock({ polls in
                polls += 1
                return polls
            }) {
            case 1: return (.ok, Fixtures.events("c0"))
            case 2: return (.ok, Fixtures.events("c1", [event]))
            default: return (.unauthorized, Fixtures.error("unauthorized"))
            }
        }
    }

    func testAHouseholdEventReadsMeAgainSoRequestsGoOffWithTheSetting() async throws {
        XCTAssertTrue(app.model.requestsOffered)
        app.routes.routes["GET /me"] = (.ok, Fixtures.me)
        serve(#"{"kind":"household"}"#)
        let following = Task { await app.model.followHousehold(inView: true) }
        defer { following.cancel() }
        try await until { !app.model.requestsOffered }
        XCTAssertTrue(
            app.routes.queries(.get, "/events").allSatisfy { $0 == "" || $0.contains("kinds=household") },
            "the poll names the household kind, which a server sends only to one that asks")
        XCTAssertTrue(app.routes.queries(.get, "/events").contains { $0.contains("kinds=household") })
    }

    func testAnAppOutOfViewFollowsNothing() async throws {
        await app.model.followHousehold(inView: false)
        XCTAssertTrue(app.routes.queries(.get, "/events").isEmpty)
    }

    func testARequestEventReadsTheScreenAgainAndAnotherKindDoesNot() async throws {
        let reads = Mutex(0)
        serve(#"{"kind":"request","change":"withdrawn","requestId":"\#(UID.n(70))"}"#)
        let following = Task { await app.model.followRequests { reads.withLock { $0 += 1 } } }
        defer { following.cancel() }
        try await until { reads.withLock { $0 } == 1 }
        XCTAssertTrue(app.routes.queries(.get, "/events").contains { $0.contains("kinds=request") })
        following.cancel()
        await following.value

        let others = Mutex(0)
        serve(#"{"kind":"playlist"}"#)
        let again = Task { await app.model.followRequests { others.withLock { $0 += 1 } } }
        defer { again.cancel() }
        try await until { app.routes.queries(.get, "/events").count >= 6 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(others.withLock { $0 }, 0)
    }
}
