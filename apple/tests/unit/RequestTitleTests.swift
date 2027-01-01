import Foundation
import RabbitEarsAPI
import Synchronization
import XCTest

@testable import RabbitEarsKit

@MainActor
final class RequestTitleTests: XCTestCase {
    var app: RequestsApp!

    override func setUp() async throws { app = try await RequestsApp() }
    override func tearDown() { app.remove() }

    private func model(
        _ key: RequestKey, inLibrary: @escaping (UID) -> Bool = { _ in true }
    ) async -> RequestTitleModel {
        let model = RequestTitleModel(app: app.model, key: key, inLibrary: inLibrary)
        await model.load()
        return model
    }

    private nonisolated static func tmdbId(of sent: RoutingTransport.Sent) -> Int {
        let json = try? JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? [String: Any]
        return json?["tmdbId"] as? Int ?? 0
    }

    private func body(_ index: Int = 0) throws -> [String: Any] {
        let sent = app.calls(.post, "/requests")
        let data = Data(try XCTUnwrap(sent[index].body).utf8)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: A movie

    func testAMovieAsksOnceAndThenShowsItsRequestsState() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1))
        app.routes.routes["POST /requests"] = (.created, Fixtures.mediaRequest(70, 1))
        let model = await model(RequestKey(.movie, 1))
        XCTAssertEqual(model.lead, .request)
        XCTAssertEqual(model.meta, "1h 54m · Drama, Crime · Released May 1, 2024")
        XCTAssertEqual(model.year, "2024")

        await model.request()
        XCTAssertEqual(try body()["kind"] as? String, "movie")
        XCTAssertEqual(try body()["tmdbId"] as? Int, 1)
        XCTAssertNil(try body()["seasons"])
        XCTAssertEqual(model.lead, .status(.pending), "shown at once, without reading the page again")
        XCTAssertEqual(app.calls(.get, "/discover/movies/1").count, 1)
    }

    func testARequestPressedTwiceIsSentOnce() async throws {
        let gate = Gate()
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1))
        app.routes.routes["POST /requests"] = (.created, Fixtures.mediaRequest(70, 1))
        let model = await model(RequestKey(.movie, 1))
        app.routes.hold = { sent in if sent.path == "/requests" { try await gate.wait() } }
        let first = Task { await model.request() }
        try await until { model.sending }
        XCTAssertFalse(model.canRequest)
        await model.request()
        gate.open()
        await first.value
        XCTAssertEqual(app.calls(.post, "/requests").count, 1)
    }

    func testTheReasonOfADeclinedOrFailedRequestIsReadFromItsOwnPage() async throws {
        for status in ["declined", "failed"] {
            app.routes.routes["GET /discover/movies/1"] = (
                .ok, Fixtures.discoverMovie(1, request: (70, status))
            )
            app.routes.routes["GET /requests/\(UID.n(70))"] = (
                .ok, Fixtures.mediaRequest(70, 1, status: status, reason: "Better edition soon.")
            )
            let model = await model(RequestKey(.movie, 1))
            XCTAssertEqual(model.page?.reason, "Better edition soon.")
            XCTAssertEqual(model.lead, .status(RequestStatus(rawValue: status)!))
        }
    }

    func testAReasonAReaderMayNotSeeIsLeftOut() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, request: (70, "declined")))
        app.routes.routes["GET /requests/\(UID.n(70))"] = (.notFound, Fixtures.error("not_found"))
        let model = await model(RequestKey(.movie, 1))
        XCTAssertNil(model.page?.reason)
        XCTAssertEqual(model.lead, .status(.declined))
        XCTAssertNil(model.error)
    }

    func testAMoviesRequestIsShownOnlyWhileItHoldsTheMovie() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, request: (70, "available")))
        let leftTheLibrary = await model(RequestKey(.movie, 1))
        XCTAssertEqual(leftTheLibrary.lead, .request, "a request that was fulfilled asks again")
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, request: (70, "processing")))
        let held = await model(RequestKey(.movie, 1))
        XCTAssertEqual(held.lead, .status(.processing))
    }

    func testAnUnknownStatusShowsNoTagAndNoButton() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, request: (70, "on_hold")))
        let model = await model(RequestKey(.movie, 1))
        XCTAssertNil(model.lead)
        XCTAssertNotNil(model.page, "the page reads")
    }

    // MARK: The library

    func testATitleInTheLibraryOpensItsPageOnceTheReplicaHoldsItAndSaysAvailableUntil() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, item: 20))
        let held = await model(RequestKey(.movie, 1)) { $0 == 20 }
        XCTAssertEqual(held.lead, .available(open: 20))
        let missing = await model(RequestKey(.movie, 1)) { _ in false }
        XCTAssertEqual(missing.lead, .available(open: nil), "never an empty or broken page")
        XCTAssertNotNil(missing.page)
    }

    // MARK: Refusals

    func testAnAvailableAndADeclinedRefusalHaveTheirOwnWords() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1))
        let model = await model(RequestKey(.movie, 1))
        app.routes.routes["POST /requests"] = (.badRequest, Fixtures.error("request_declined"))
        await model.request()
        XCTAssertEqual(model.requestError, "This title’s request was declined.")
        app.routes.routes["POST /requests"] = (.badRequest, Fixtures.error("bad_request", "Nope."))
        await model.request()
        XCTAssertEqual(model.requestError, "Nope.")
        XCTAssertEqual(model.lead, .request, "still open to ask")
    }

    func testAConflictSaysWhyAndReadsThePageAgain() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1))
        let model = await model(RequestKey(.movie, 1))
        app.routes.routes["POST /requests"] = (.conflict, Fixtures.error("available"))
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1, item: 20))
        await model.request()
        XCTAssertEqual(model.requestError, "This title is already in the library.")
        XCTAssertEqual(app.calls(.get, "/discover/movies/1").count, 2)
        XCTAssertEqual(model.lead, .available(open: 20))
    }

    func testAFailedPageReadSaysWhyOnlyWhileThereIsNoPage() async throws {
        app.routes.routes["GET /discover/movies/1"] = (
            .notFound, Fixtures.error("not_found", "TMDB has no such title.")
        )
        let model = await model(RequestKey(.movie, 1))
        XCTAssertNil(model.page)
        XCTAssertEqual(model.error, "TMDB has no such title.")
        app.routes.routes["GET /discover/movies/1"] = (.ok, Fixtures.discoverMovie(1))
        await model.load()
        XCTAssertNil(model.error)
        app.routes.routes["GET /discover/movies/1"] = (.serviceUnavailable, Fixtures.error("upstream_unavailable"))
        await model.load()
        XCTAssertNotNil(model.page, "a read that fails leaves the page")
        XCTAssertNil(model.error)
    }

    // MARK: A collection

    /// The page of movie `own` of the saga; `taken` is the request for movie 2 the server now holds.
    private func saga(_ own: Int = 1, taken: Bool = false) -> String {
        let second = taken ? (id: UID.n(80), status: "pending") : nil
        return Fixtures.discoverMovie(
            own,
            collection: Fixtures.collection(
                "Lantern Saga",
                parts: [
                    Fixtures.discoverTitle(1, date: "2019-01-01"),
                    Fixtures.discoverTitle(2, date: "2021-01-01", request: second),
                    Fixtures.discoverTitle(3, date: "2023-01-01", item: 20),
                    Fixtures.discoverTitle(4, date: nil, request: (71, "pending")),
                    Fixtures.discoverTitle(5, date: "2025-01-01", request: (72, "available")),
                ]
            ), request: own == 2 ? second : nil)
    }

    func testTheCollectionListsItsMoviesLockingThoseHeldAndMarkingThePageOwn() async throws {
        app.routes.routes["GET /discover/movies/2"] = (.ok, saga(2))
        let model = await model(RequestKey(.movie, 2))
        XCTAssertEqual(model.collectionName, "Lantern Saga")
        XCTAssertEqual(
            model.partRows.map { [$0.thisMovie, $0.locked, $0.checked] },
            [
                [false, false, false], [true, false, false], [false, true, true], [false, true, true],
                [false, false, false],
            ])
        XCTAssertEqual(
            model.partRows.map(\.status), [nil, nil, .available, .pending, nil],
            "a fulfilled request left the library and is open again")
        XCTAssertEqual(model.partRows.map(\.year), ["2019", "2021", "2023", nil, "2025"])
        XCTAssertEqual(model.partsSummary, "Nothing selected")
        XCTAssertFalse(model.canRequestParts)
    }

    func testSelectAllAndNoneTakeOnlyTheOpenMoviesAndEachIsDisabledWhereItChangesNothing() async throws {
        app.routes.routes["GET /discover/movies/2"] = (.ok, saga(2))
        let model = await model(RequestKey(.movie, 2))
        XCTAssertTrue(model.canSelectAllParts)
        XCTAssertFalse(model.canSelectNoParts)
        model.selectParts(all: true)
        XCTAssertEqual(model.pickedParts, [1, 2, 5])
        XCTAssertFalse(model.canSelectAllParts)
        XCTAssertTrue(model.canSelectNoParts)
        XCTAssertEqual(model.partsSummary, "3 movies selected")
        model.toggle(part: 3)
        XCTAssertEqual(model.pickedParts, [1, 2, 5], "a locked movie takes no pick")
        model.toggle(part: 1)
        XCTAssertEqual(model.partsSummary, "2 movies selected")
        model.selectParts(all: false)
        XCTAssertEqual(model.pickedParts, [])
    }

    func testEachPickedMovieIsAskedForInTurnAndTheFirstRefusalIsSaidAfterTryingAll() async throws {
        let taken = Mutex(false)
        let (open, held) = (saga(2), saga(2, taken: true))
        app.routes.respond = { @Sendable sent in
            if sent.path == "/discover/movies/2" { return (.ok, taken.withLock { $0 } ? held : open) }
            guard sent.path == "/requests", sent.method == .post else { return nil }
            switch Self.tmdbId(of: sent) {
            case 1: return (.conflict, Fixtures.error("request_declined"))
            case 2:
                taken.withLock { $0 = true }
                return (.created, Fixtures.mediaRequest(80, 2))
            default: return (.conflict, Fixtures.error("available"))
            }
        }
        let model = await model(RequestKey(.movie, 2))
        model.selectParts(all: true)
        await model.requestParts()
        XCTAssertEqual(try (0..<3).map { try body($0)["tmdbId"] as? Int }, [1, 2, 5], "in turn, none skipped")
        XCTAssertEqual(model.partsError, "This title’s request was declined.", "the first, after all were tried")
        XCTAssertEqual(model.partRows.map(\.status)[1], .pending, "the one taken shows")
        XCTAssertEqual(app.calls(.get, "/discover/movies/2").count, 2, "a conflict reads the page again")
        XCTAssertEqual(model.pickedParts, [1, 2, 5], "a partial failure keeps the picks")
        XCTAssertEqual(model.lead, .status(.pending), "its own row is the page's request")
        XCTAssertFalse(model.sending)
    }

    func testEveryPickedMovieTakenClearsThePicksAndEachIsShownLocked() async throws {
        app.routes.routes["GET /discover/movies/1"] = (.ok, saga(1))
        app.routes.respond = { @Sendable sent in
            guard sent.path == "/requests", sent.method == .post else { return nil }
            let id = Self.tmdbId(of: sent)
            return (.created, Fixtures.mediaRequest(UID.n(80 + id), id))
        }
        let model = await model(RequestKey(.movie, 1))
        model.toggle(part: 1)
        model.toggle(part: 2)
        await model.requestParts()
        XCTAssertNil(model.partsError)
        XCTAssertEqual(model.pickedParts, [])
        XCTAssertEqual(model.partRows.map(\.locked), [true, true, true, true, false])
        XCTAssertEqual(model.lead, .status(.pending))
    }

    // MARK: A show

    private func show(request: (id: UID, status: String)? = nil) -> String {
        Fixtures.discoverShow(
            5,
            seasons: [
                Fixtures.season(1, available: true), Fixtures.season(2, requested: true), Fixtures.season(3),
                Fixtures.season(4, name: "Finale"),
            ], request: request)
    }

    func testShowsSeasonsAreAChecklistWhoseHeldOnesAreLockedWithTheirStatus() async throws {
        app.routes.routes["GET /discover/shows/5"] = (.ok, show(request: (70, "pending")))
        let model = await model(RequestKey(.show, 5))
        XCTAssertNil(model.lead, "a show's seasons say the rest")
        XCTAssertEqual(model.meta, "49m · 4 seasons · Drama, Mystery")
        XCTAssertEqual(model.seasonRows.map(\.title), ["Season 1", "Season 2", "Season 3", "Finale"])
        XCTAssertEqual(
            model.seasonRows.map(\.detail),
            ["8 episodes · 2023", "8 episodes · 2023", "8 episodes · 2023", "8 episodes · 2023"])
        XCTAssertEqual(model.seasonRows.map(\.status), [.available, .pending, nil, nil])
        XCTAssertEqual(model.seasonRows.map(\.locked), [true, true, false, false])
        XCTAssertEqual(model.seasonRows.map(\.checked), [true, true, false, false])
        XCTAssertEqual(model.seasonsSummary, "Nothing new to request")
        XCTAssertFalse(model.canRequest)
    }

    func testOnlyThePickedNewSeasonsAreSentAndThenLock() async throws {
        app.routes.routes["GET /discover/shows/5"] = (.ok, show())
        app.routes.routes["POST /requests"] = (
            .created, Fixtures.mediaRequest(70, 5, "show", seasons: [(2, false), (3, false)])
        )
        let model = await model(RequestKey(.show, 5))
        model.toggle(season: 1)
        model.toggle(season: 3)
        model.toggle(season: 2)
        model.toggle(season: 2)
        XCTAssertEqual(model.seasonsSummary, "1 season selected")
        model.selectSeasons(all: true)
        XCTAssertEqual(model.pickedSeasons, [3, 4], "All takes the open seasons")
        XCTAssertFalse(model.canSelectAllSeasons)
        model.toggle(season: 4)
        await model.request()
        XCTAssertEqual(try body()["kind"] as? String, "show")
        XCTAssertEqual(try body()["seasons"] as? [Int], [3])
        XCTAssertEqual(model.seasonRows.map(\.locked), [true, true, true, false])
        XCTAssertEqual(model.seasonRows.map(\.status), [.available, .pending, .pending, nil])
        XCTAssertEqual(model.seasonsSummary, "Nothing new to request")
        XCTAssertNil(model.lead)
    }

    func testADeclinedShowClosesItsList() async throws {
        app.routes.routes["GET /discover/shows/5"] = (.ok, show(request: (70, "declined")))
        app.routes.routes["GET /requests/\(UID.n(70))"] = (
            .ok, Fixtures.mediaRequest(70, 5, "show", status: "declined")
        )
        let model = await model(RequestKey(.show, 5))
        XCTAssertFalse(model.seasonsOpen)
        XCTAssertEqual(model.lead, .status(.declined))
        XCTAssertEqual(model.seasonRows.map(\.locked), [true, true, true, true])
        model.toggle(season: 3)
        XCTAssertEqual(model.pickedSeasons, [], "nothing is picked from a closed list")
        XCTAssertEqual(model.seasonRows[1].status, .declined, "a requested season wears the request's status")
    }

    func testAFailedShowShowsItsStateAndKeepsItsListOpen() async throws {
        app.routes.routes["GET /discover/shows/5"] = (.ok, show(request: (70, "failed")))
        app.routes.routes["GET /requests/\(UID.n(70))"] = (
            .ok, Fixtures.mediaRequest(70, 5, "show", status: "failed", reason: "No source.")
        )
        let model = await model(RequestKey(.show, 5))
        XCTAssertEqual(model.lead, .status(.failed))
        XCTAssertTrue(model.seasonsOpen)
        XCTAssertEqual(model.page?.reason, "No source.")
    }

    func testAShowWithNoSeasonsPickedAsksForNothing() async throws {
        app.routes.routes["GET /discover/shows/5"] = (.ok, show())
        let model = await model(RequestKey(.show, 5))
        await model.request()
        XCTAssertTrue(app.calls(.post, "/requests").isEmpty)
    }
}
