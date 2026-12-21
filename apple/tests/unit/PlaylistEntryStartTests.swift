import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Severance's two seasons of two episodes, and three movies.
private func sampleCatalog(watch: [String] = []) -> Catalog {
    let items = [
        Fixtures.item(10, "show", "Severance"),
        Fixtures.item(11, "season", "Season 1", parent: 10, season: 1),
        Fixtures.item(12, "season", "Season 2", parent: 10, season: 2),
        Fixtures.item(101, "episode", "Good News", parent: 11, season: 1, episode: 1),
        Fixtures.item(102, "episode", "Half Loop", parent: 11, season: 1, episode: 2),
        Fixtures.item(201, "episode", "Hello", parent: 12, season: 2, episode: 1),
        Fixtures.item(202, "episode", "Goodbye", parent: 12, season: 2, episode: 2),
        Fixtures.item(20, "movie", "Dune"),
        Fixtures.item(21, "movie", "Arrival"),
        Fixtures.item(22, "movie", "Bluey Movie"),
    ].map { Fixtures.decode($0, as: Item.self) }
    return Catalog(items: items, watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) })
}

/// Play on one entry of a playlist: a movie (entry 1), Severance (entry 2), a collection of the two movies
/// (entry 3) and a channel of three videos (entry 4).
final class PlaylistEntryStartTests: XCTestCase {
    private let rows: [PlayOrderRow] =
        [
            (1, 22, "movie"), (2, 101, "episode"), (2, 102, "episode"), (2, 201, "episode"), (2, 202, "episode"),
            (3, 20, "movie"), (3, 21, "movie"),
        ]
        .map { Fixtures.decode(Fixtures.row(entry: UID.n($0.0), item: UID.n($0.1), kind: $0.2), as: PlayOrderRow.self) }
        + [(70, "2026-11-10"), (71, "2026-11-14"), (72, "2026-11-12")].map { id, published in
            Fixtures.decode(
                #"{"entryId":"\#(UID.n(4))","itemId":"\#(UID.n(id))","kind":"video","#
                    + #""video":\#(Fixtures.video(UID.n(id), "Video \(id)", published: published))}"#,
                as: PlayOrderRow.self)
        }

    func testATitleStartsAtItsRowAndAnEntryWithNoRowsNowhere() {
        XCTAssertEqual(sampleCatalog().start(ofEntry: 1, in: rows), 0)
        XCTAssertNil(sampleCatalog().start(ofEntry: 9, in: rows))
    }

    func testAShowResumesItsEpisodeInProgressElseTheOneAfterTheLastWatchedElseItsFirst() {
        XCTAssertEqual(sampleCatalog().start(ofEntry: 2, in: rows), 1)
        let inProgress = sampleCatalog(watch: [
            Fixtures.watch(101, watched: true, played: "2026-05-01T00:00:00Z"),
            Fixtures.watch(201, position: 60_000, played: "2026-05-02T00:00:00Z"),
        ])
        XCTAssertEqual(inProgress.start(ofEntry: 2, in: rows), 3)
        let watched = sampleCatalog(watch: [Fixtures.watch(101, watched: true, played: "2026-05-01T00:00:00Z")])
        XCTAssertEqual(watched.start(ofEntry: 2, in: rows), 2)
    }

    func testACollectionResumesItsMovieInProgressElseTheOneAfterTheLastPlayedElseItsFirst() {
        XCTAssertEqual(sampleCatalog().start(ofEntry: 3, in: rows), 5)
        let played = sampleCatalog(watch: [Fixtures.watch(20, watched: true, played: "2026-05-01T00:00:00Z")])
        XCTAssertEqual(played.start(ofEntry: 3, in: rows), 6)
        let inProgress = sampleCatalog(watch: [Fixtures.watch(21, position: 60_000, played: "2026-05-01T00:00:00Z")])
        XCTAssertEqual(inProgress.start(ofEntry: 3, in: rows), 6)
    }

    func testAChannelResumesItsVideoInProgressElseItsNewest() {
        XCTAssertEqual(sampleCatalog().start(ofEntry: 4, in: rows), 8)
        var resuming = rows
        resuming[9] = Fixtures.decode(
            #"{"entryId":"\#(UID.n(4))","itemId":"\#(UID.n(72))","kind":"video","#
                + #""video":\#(Fixtures.video(UID.n(72), "Video 72", published: "2026-11-12", position: 60_000))}"#,
            as: PlayOrderRow.self)
        XCTAssertEqual(sampleCatalog().start(ofEntry: 4, in: resuming), 9)
    }
}
