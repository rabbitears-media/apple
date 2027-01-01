import Foundation
import RabbitEarsAPI
import Synchronization
import XCTest

@testable import RabbitEarsKit

/// The later kinds of server events, which a server sends only to a poll that names them.
@MainActor
final class LiveKindsTests: XCTestCase {
    var transport: RoutingTransport!
    var feed: LiveFeed!
    var client: Client!

    override func setUp() async throws {
        transport = RoutingTransport()
        feed = LiveFeed()
        client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport)
    }

    func testAPollNamesTheKindsItsCallersHoldAndContinuesFromItsCursorWhenTheyChange() async throws {
        let served = Mutex(0)
        transport.respond = { @Sendable sent in
            guard sent.path == "/events" else { return nil }
            let count = served.withLock { count in
                count += 1
                return count
            }
            return (.ok, Fixtures.events("c\(count)"))
        }
        transport.hold = { _ in try await Task.sleep(for: .milliseconds(20)) }
        feed.start(client, kinds: [.request])
        try await until { transport.queries(.get, "/events").count >= 3 }
        feed.start(client, kinds: [.household, .request])
        let before = transport.queries(.get, "/events").count
        try await until { transport.queries(.get, "/events").count >= before + 2 }
        feed.stop(kinds: [.household, .request])
        let after = transport.queries(.get, "/events")
        XCTAssertFalse(after[0].contains("after="), "the first asks for the cursor to start from")
        XCTAssertTrue(after[0].contains("kinds=request"))
        XCTAssertFalse(after[0].contains("household"))
        let both = try XCTUnwrap(after.last { $0.contains("kinds=household") })
        XCTAssertTrue(both.contains("kinds=request"))
        XCTAssertTrue(both.contains("after=c"), "the restart goes on from the cursor it had")
        feed.stop(kinds: [.request])
        try await Task.sleep(for: .milliseconds(100))
        let settled = transport.queries(.get, "/events").count
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(transport.queries(.get, "/events").count, settled, "the last to stop ends the poll")
    }
}
