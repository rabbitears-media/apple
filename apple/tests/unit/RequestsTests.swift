import Foundation
import RabbitEarsAPI
import Synchronization
import XCTest

@testable import RabbitEarsKit

/// Requests is shown only while Me says so and the server lists withdrawing, and every screen reads the server.
@MainActor
final class RequestsGateTests: XCTestCase {
    func testItIsOfferedOnlyWhileMeAllowsItAndTheServerListsWithdrawing() async throws {
        for (requesting, features, offered) in [
            (true, ["request-withdraw"], true), (true, ["other"], false), (true, [], false),
            (false, ["request-withdraw"], false),
        ] {
            let app = try await RequestsApp(requesting: requesting, features: features)
            defer { app.remove() }
            XCTAssertEqual(app.model.requestsOffered, offered, "requests \(requesting), features \(features)")
        }
    }

    func testWithdrawingIsDeclaredForTheReleaseThatAddedIt() {
        XCTAssertEqual(ServerFeature.known.first { $0.name == "request-withdraw" }?.since, "0.64.0")
    }

    func testTheStatusesAreLabeledAndColoredAsTheWebClientDoes() {
        XCTAssertEqual(
            RequestStatus.allCases.map { $0.label ?? "" },
            ["Requested", "Approved", "Declined", "Processing", "Failed", "Available"])
        XCTAssertEqual(
            RequestStatus.allCases.map(\.rgb), [0xF2B33D, 0xF2F2F7, 0x98989D, 0x64A8FF, 0xFF6B6B, 0x5BD47A])
        XCTAssertNil(RequestStatus.unknown("held").label, "a status this build does not know shows no tag")
    }
}

@MainActor
final class RequestsBrowseTests: XCTestCase {
    var app: RequestsApp!
    var model: RequestsBrowseModel!

    override func setUp() async throws {
        app = try await RequestsApp()
        model = RequestsBrowseModel(app: app.model)
    }

    override func tearDown() { app.remove() }

    private func rows() throws -> [RequestsBrowseModel.Row] {
        guard case .rows(let rows) = model.content else {
            XCTFail("not rows: \(model.content)")
            return []
        }
        return rows
    }

    func testTheRowsComeInTheirOrderWithEmptyOnesLeftOutAndAnUnknownOneByItsId() async throws {
        app.routes.routes["GET /discover"] = (
            .ok,
            Fixtures.discoverRows([
                ("trending", [Fixtures.discoverTitle(1), Fixtures.discoverTitle(2, "show")]), ("popular_movies", []),
                ("upcoming_shows", [Fixtures.discoverTitle(3, "show")]), ("staff_picks", [Fixtures.discoverTitle(4)]),
                ("popular_shows", [Fixtures.discoverTitle(5, "podcast")]),
            ])
        )
        XCTAssertEqual(model.content, .loading)
        await model.load()
        let rows = try rows()
        XCTAssertEqual(rows.map(\.label), ["Trending", "Upcoming shows", "staff_picks"])
        XCTAssertEqual(rows.first?.titles.map(\.title), ["Title 1", "Title 2"])
        XCTAssertEqual(rows.first?.titles.map(\.caption), ["Movie · 2024", "TV · 2024"])
    }

    func testATitleIsMarkedByTheLibraryElseByItsRequest() async throws {
        app.routes.routes["GET /discover"] = (
            .ok,
            Fixtures.discoverRows([
                (
                    "trending",
                    [
                        Fixtures.discoverTitle(1, item: 20, request: (70, "pending")),
                        Fixtures.discoverTitle(2, request: (71, "declined")), Fixtures.discoverTitle(3),
                    ]
                )
            ])
        )
        await model.load()
        XCTAssertEqual(try rows().first?.titles.map(\.state), [.available, .declined, nil])
    }

    func testATitleOpensTheLibrarysPageOnlyWhileTheReplicaHoldsItElseItsOwn() async throws {
        app.routes.routes["GET /discover"] = (
            .ok,
            Fixtures.discoverRows([("trending", [Fixtures.discoverTitle(1, item: 20), Fixtures.discoverTitle(2)])])
        )
        await model.load()
        let titles = try XCTUnwrap(rows().first?.titles)
        XCTAssertEqual(titles[0].target { $0 == 20 }, .library(20))
        XCTAssertEqual(titles[0].target { _ in false }, .page(RequestKey(.movie, 1)), "not in the replica yet")
        XCTAssertEqual(titles[1].target { _ in true }, .page(RequestKey(.movie, 2)))
    }

    func testAFailedReadSaysSoOnlyWhileNothingShows() async throws {
        app.routes.routes["GET /discover"] = (
            .serviceUnavailable, Fixtures.error("upstream_unavailable", "TMDB is down.")
        )
        await model.load()
        XCTAssertEqual(model.content, .failed("TMDB is down."))
        app.routes.routes["GET /discover"] = (
            .ok, Fixtures.discoverRows([("trending", [Fixtures.discoverTitle(1)])])
        )
        await model.load()
        XCTAssertEqual(try rows().count, 1)
        app.routes.routes["GET /discover"] = (
            .serviceUnavailable, Fixtures.error("upstream_unavailable", "TMDB is down.")
        )
        await model.load()
        XCTAssertEqual(try rows().count, 1, "a read that fails leaves the rows")
    }

    func testASearchGroupsMoviesThenTVAndSaysWhenNothingMatches() async throws {
        app.routes.respond = { @Sendable sent in
            guard sent.path == "/discover/search" else { return nil }
            return sent.query.contains("q=lantern")
                ? (
                    .ok,
                    Fixtures.discoverSearch([
                        Fixtures.discoverTitle(2, "show"), Fixtures.discoverTitle(1), Fixtures.discoverTitle(3),
                    ])
                ) : (.ok, Fixtures.discoverSearch([]))
        }
        await model.search(" lantern ")
        guard case .found(let found) = model.content else { return XCTFail("\(model.content)") }
        XCTAssertEqual(found.movies.map(\.tmdbId), [1, 3])
        XCTAssertEqual(found.shows.map(\.tmdbId), [2])
        XCTAssertNil(found.nothing)
        XCTAssertEqual(app.routes.queries(.get, "/discover/search"), ["q=lantern"], "trimmed")

        await model.search("zzz")
        guard case .found(let none) = model.content else { return XCTFail("\(model.content)") }
        XCTAssertEqual(none.nothing, "Nothing matches “zzz”.")
    }

    func testAnUnavailableSearchHasItsOwnWordsAndAnyOtherFailureItsMessage() async throws {
        app.routes.routes["GET /discover/search"] = (
            .serviceUnavailable, Fixtures.error("upstream_unavailable", "TMDB")
        )
        await model.search("lantern")
        XCTAssertEqual(model.content, .failed("Search is unavailable right now. Try again in a moment."))
        app.routes.routes["GET /discover/search"] = (.badRequest, Fixtures.error("bad_request", "Too long."))
        await model.search("lantern2")
        XCTAssertEqual(model.content, .failed("Too long."))
    }

    func testAnAnswerThatArrivesAfterANewerSearchWasAskedForIsDropped() async throws {
        let gate = Gate()
        app.routes.hold = { sent in if sent.query.contains("q=slow") { try await gate.wait() } }
        app.routes.respond = { @Sendable sent in
            guard sent.path == "/discover/search" else { return nil }
            return (
                .ok,
                Fixtures.discoverSearch([Fixtures.discoverTitle(sent.query.contains("q=slow") ? 1 : 2)])
            )
        }
        let slow = Task { await model.search("slow") }
        try await until { !app.routes.queries(.get, "/discover/search").isEmpty }
        await model.search("fast")
        gate.open()
        await slow.value
        guard case .found(let found) = model.content else { return XCTFail("\(model.content)") }
        XCTAssertEqual(found.query, "fast")
        XCTAssertEqual(found.movies.map(\.tmdbId), [2])
        XCTAssertEqual(model.query, "fast")
    }

    func testTypingWaitsForAPauseAndEmptyingTheBoxShowsTheRowsAgain() async throws {
        app.routes.routes["GET /discover"] = (
            .ok, Fixtures.discoverRows([("trending", [Fixtures.discoverTitle(1)])])
        )
        app.routes.routes["GET /discover/search"] = (.ok, Fixtures.discoverSearch([Fixtures.discoverTitle(2)]))
        await model.load()

        let early = Task { await model.typed("lan", pause: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(50))
        early.cancel()
        await early.value
        XCTAssertTrue(app.routes.queries(.get, "/discover/search").isEmpty, "another keystroke ended the wait")

        await model.typed("lantern", pause: .zero)
        guard case .found = model.content else { return XCTFail("\(model.content)") }
        await model.typed("  ", pause: .zero)
        XCTAssertEqual(try rows().count, 1)
        XCTAssertEqual(model.query, "")
    }

    func testAnEventReadsTheSearchAgainAndTheNewAnswerReplacesTheOld() async throws {
        let status = Mutex("pending")
        app.routes.respond = { @Sendable sent in
            guard sent.path == "/discover/search" else { return nil }
            return (.ok, Fixtures.discoverSearch([Fixtures.discoverTitle(1, request: (70, status.withLock { $0 }))]))
        }
        await model.search("lantern")
        status.withLock { $0 = "approved" }
        await model.load()
        guard case .found(let found) = model.content else { return XCTFail("\(model.content)") }
        XCTAssertEqual(found.movies.first?.state, .approved)
    }

    func testARequestsOffAnswerReadsMeAgainAndEndsTheScreens() async throws {
        XCTAssertTrue(app.model.requestsOffered)
        app.routes.routes["GET /me"] = (.ok, Fixtures.me)
        app.routes.routes["GET /discover"] = (.forbidden, Fixtures.error("requests_off"))
        await model.load()
        XCTAssertEqual(model.content, .failed("Requests are turned off."))
        XCTAssertFalse(app.model.requestsOffered)
    }

    func testOfflineTheCallFailsAsEveryOtherDoes() async throws {
        app.app.offline()
        await model.load()
        XCTAssertEqual(model.content, .failed(AppError.unreachable.localizedDescription))
    }
}
