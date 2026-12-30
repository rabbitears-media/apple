import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A watch rows reload reads, patches and keeps the kept answer off the
/// main actor, and shows nothing once a newer load has begun.
extension HomeModelTests {
    /// The kept answer is patched as the screen is: the watch rows as the server has them, every other row as kept.
    func testAWatchRowsReloadPatchesTheKeptAnswerAsKept() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(.continueWatching, movie(20, "Dune", position: 60_000)), rows(.nextUp, movie(22, "Heat")),
                rows(.recentlyAdded, movie(21, "Arrival")),
            ])
        let home = HomeModel()
        await home.load(catalog(replica), server: server)
        try answer(1, [rows(.continueWatching, movie(22, "Heat", position: 1000)), rows(.onNow, movie(20, "Dune"))])

        await home.reloadWatchRows(catalog(replica), server: server)

        let data = try XCTUnwrap(replica.kept(AppModel.keptHome(server, 1)))
        let kept = try DownloadStore.decoder.decode(Home.self, from: data)
        XCTAssertEqual(kept.rows.map(\.kind), [.continueWatching, .onNow, .recentlyAdded])
        XCTAssertEqual(kept.rows.map { $0.items.map(\.id) }, [[22], [20], [21]])
        XCTAssertEqual(kept.rows.first?.entries.first?.watchState?.positionMs, 1000)
    }

    /// A watch reload answered after a newer load began shows nothing of it.
    func testAWatchRowsAnswerLandingAfterANewerLoadIsNotShown() async throws {
        let (replica, home) = (try library(), HomeModel())
        try answer(1, [rows(.continueWatching, movie(20, "Dune")), rows(.recentlyAdded, movie(21, "Arrival"))])
        await home.load(catalog(replica), server: server)
        let watch = try XCTUnwrap(
            String(
                bytes: DownloadStore.encoder.encode(Home(rows: [rows(.continueWatching, movie(22, "Heat"))])),
                encoding: .utf8))
        transport.respond = { $0.query.contains("rows=") ? (.ok, watch) : nil }
        transport.hold = { [latch] sent in if sent.query.contains("rows=") { await latch.wait() } }
        let reload = Task { await home.reloadWatchRows(catalog(replica), server: server) }
        try await until { transport.sent.count == 2 }

        try answer(1, [rows(.recentlyAdded, movie(21, "Arrival"))])
        await home.load(catalog(replica), server: server)
        latch.open()
        let reloaded = await reload.value

        XCTAssertFalse(reloaded)
        XCTAssertEqual(titles(home), [["Arrival"]], "the older watch answer does not return Heat to the screen")
    }

    /// A program starting or ending reloads the On now row alone, on the screen and in the kept answer.
    func testAnOnNowReloadAsksForThatRowAloneAndKeepsTheRest() async throws {
        let replica = try library()
        try answer(
            1,
            [
                rows(.continueWatching, movie(20, "Dune", position: 60_000)), rows(.onNow, movie(21, "Arrival")),
                rows(.recentlyAdded, movie(22, "Heat")),
            ])
        let home = HomeModel()
        await home.load(catalog(replica), server: server)
        try answer(1, [rows(.continueWatching, movie(21, "Arrival")), rows(.onNow, movie(20, "Dune"))])

        let reloaded = await home.reloadWatchRows(catalog(replica), server: server, only: [.onNow])

        XCTAssertTrue(reloaded)
        XCTAssertEqual(transport.queries(.get, "/profiles/\(UID.n(1))/home").last?.hasSuffix("&rows=on_now"), true)
        XCTAssertEqual(titles(home), [["Dune"], ["Dune"], ["Heat"]], "Continue watching as it was")
        let kept = try DownloadStore.decoder.decode(
            Home.self, from: XCTUnwrap(replica.kept(AppModel.keptHome(server, 1))))
        XCTAssertEqual(kept.rows.map { $0.items.map(\.id) }, [[20], [20], [22]])
    }
}
