import Foundation
import RabbitEarsAPI
import Synchronization
import XCTest

@testable import RabbitEarsKit

@MainActor
final class MyRequestsTests: XCTestCase {
    var app: RequestsApp!
    var model: MyRequestsModel!

    override func setUp() async throws {
        app = try await RequestsApp()
        model = MyRequestsModel(app: app.model)
        app.routes.routes["GET /requests"] = (
            .ok,
            Fixtures.mediaRequests([
                Fixtures.mediaRequest(73, 7, status: "pending"),
                Fixtures.mediaRequest(
                    72, 5, "show", status: "processing", seasons: [(1, true), (2, false), (3, false)]),
                Fixtures.mediaRequest(71, 3, status: "available", item: 20),
                Fixtures.mediaRequest(70, 2, status: "declined", reason: "Better edition soon."),
            ])
        )
    }

    override func tearDown() { app.remove() }

    func testItListsTheCallersOwnRequestsInTheOrderTheServerGives() async throws {
        await model.load()
        XCTAssertEqual(app.routes.queries(.get, "/requests"), ["mine=true"])
        let rows = try XCTUnwrap(model.rows)
        XCTAssertEqual(rows.map(\.id), [73, 72, 71, 70])
        XCTAssertEqual(rows.map(\.status), [.pending, .processing, .available, .declined])
        XCTAssertEqual(rows.map(\.title.caption), ["Movie · 2024", "TV · 2024", "Movie · 2024", "Movie · 2024"])
        XCTAssertEqual(rows.map(\.seasons), [nil, "1 of 3 seasons available", nil, nil])
        XCTAssertEqual(rows.map(\.reason), [nil, nil, nil, "Better edition soon."])
    }

    func testAnAvailableRequestWithALibraryItemOpensItAndAnyOtherItsOwnPage() async throws {
        await model.load()
        let rows = try XCTUnwrap(model.rows)
        XCTAssertEqual(rows[2].target { _ in true }, .library(20))
        XCTAssertEqual(rows[2].target { _ in false }, .page(RequestKey(.movie, 3)), "not in the replica yet")
        XCTAssertEqual(rows[0].target { _ in true }, .page(RequestKey(.movie, 7)))
        XCTAssertEqual(rows[1].target { _ in true }, .page(RequestKey(.show, 5)))
    }

    func testWithdrawSendsTheWithdrawAndRemovesTheRow() async throws {
        app.routes.routes["DELETE /requests/\(UID.n(73))"] = (.noContent, "")
        await model.load()
        await model.withdraw(try XCTUnwrap(model.rows?.first))
        XCTAssertEqual(app.routes.queries(.delete, "/requests/\(UID.n(73))"), ["withdraw=true"])
        XCTAssertEqual(model.rows?.map(\.id), [72, 71, 70])
        XCTAssertNil(model.error)
    }

    func testAWithdrawRefusedSaysWhyAndReadsTheListAgain() async throws {
        app.routes.routes["DELETE /requests/\(UID.n(73))"] = (
            .notFound, Fixtures.error("not_found", "No such request.")
        )
        await model.load()
        let first = try XCTUnwrap(model.rows?.first)
        app.routes.routes["GET /requests"] = (.ok, Fixtures.mediaRequests([Fixtures.mediaRequest(72, 5, "show")]))
        await model.withdraw(first)
        XCTAssertEqual(model.error, "No such request.")
        XCTAssertEqual(model.rows?.map(\.id), [72], "read again")
    }

    func testAWithdrawPressedTwiceIsSentOnce() async throws {
        let gate = Gate()
        app.routes.routes["DELETE /requests/\(UID.n(73))"] = (.noContent, "")
        await model.load()
        let first = try XCTUnwrap(model.rows?.first)
        app.routes.hold = { sent in if sent.method == .delete { try await gate.wait() } }
        let sending = Task { await model.withdraw(first) }
        try await until { model.withdrawing.contains(first.id) }
        await model.withdraw(first)
        gate.open()
        await sending.value
        XCTAssertEqual(app.calls(.delete, "/requests/\(UID.n(73))").count, 1)
        XCTAssertTrue(model.withdrawing.isEmpty)
    }

    func testNoRequestsIsAnEmptyListWithItsOwnWords() async throws {
        app.routes.routes["GET /requests"] = (.ok, Fixtures.mediaRequests([]))
        await model.load()
        XCTAssertEqual(model.rows, [])
        XCTAssertEqual(RequestsText.none, "You have not requested anything yet.")
    }

    func testAnUnreachableServerLeavesTheListItHas() async throws {
        await model.load()
        app.app.offline()
        await model.load()
        XCTAssertEqual(model.rows?.count, 4)
        XCTAssertNil(model.error)
    }
}
