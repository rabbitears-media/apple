import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Reads that skip what their screen does not show.
extension MusicModelTests {
    func testTheNameListsListWhatTheFullListsListWithoutTheirCounts() async throws {
        let replica = try library()
        for profile: UID in [1, 3] {
            for letter: String? in [nil, "I", "B", "Z"] {
                let filter = MusicRows.Filter(letter: letter, albumSort: .title, limit: MusicRows.Filter.all)
                let (albums, albumNames, artists, artistNames) = try await replica.read { db in
                    (
                        try MusicRows.albums(db, profile, filter).0, try MusicRows.albumNames(db, profile, filter),
                        try MusicRows.artists(db, profile, filter).0, try MusicRows.artistNames(db, profile, filter)
                    )
                }
                let shown = "\(profile) \(letter ?? "all")"
                XCTAssertEqual(
                    albumNames.map { "\($0.id) \($0.name) \($0.artistName ?? "")" },
                    albums.map { "\($0.id) \($0.title) \($0.artistName)" }, shown)
                XCTAssertEqual(artistNames.map { "\($0.id) \($0.name)" }, artists.map { "\($0.id) \($0.name)" }, shown)
                if letter == nil { XCTAssertEqual(albums.count, profile == 1 ? 5 : 4, shown) }
            }
        }
    }

    func testPopularIsReadAgainOnlyOnceTheProfilesPlaysOfTheArtistMove() async throws {
        let replica = try played()
        transport.routes["GET /music/songs"] = (.ok, Fixtures.page([Fixtures.song(7, "Undated Song")]))
        let music = model(replica)
        let detail = try await music.artist(40)
        XCTAssertEqual(detail.plays, 6, "Avery’s own: Kit’s three are another profile’s")
        try await replica.seed { db in
            try db.execute(
                sql: "UPDATE watch_state SET position_ms = 60000 WHERE account_id = ? AND item_id = ?",
                arguments: [UID.n(1), UID.n(3)])
            try db.execute(
                sql: "UPDATE watch_state SET play_count = 7 WHERE account_id = ? AND item_id = ?",
                arguments: [UID.n(3), UID.n(3)])
        }
        let held = try await music.popular(after: detail)
        XCTAssertNil(held, "a position, or another profile’s play, moves no play of Avery’s")
        XCTAssertEqual(transport.queries(.get, "/music/songs").count, 1, "the artist’s read alone")
        try await replica.seed { db in
            try db.execute(
                sql: "INSERT INTO watch_state VALUES (?, ?, 0, 1, 1, NULL, 0, NULL)", arguments: [UID.n(1), UID.n(7)])
        }
        let moved = try await music.popular(after: detail)
        XCTAssertEqual(moved?.plays, 7)
        XCTAssertEqual(moved?.popular.map(\.id), [7])
        XCTAssertEqual(transport.queries(.get, "/music/songs").count, 2)
    }
}
