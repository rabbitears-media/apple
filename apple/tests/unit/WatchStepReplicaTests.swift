import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Each model the replica builds carries the watchStep the server's answer for the same rows carries: a title
/// by its position over the runtime it is stepped by, a container by its titles the profile may see, an empty
/// one 100, and music none.
final class WatchStepReplicaTests: XCTestCase {
    var fixture: ReplicaFixture!

    override func setUp() { fixture = ReplicaFixture() }
    override func tearDown() { fixture.remove() }

    /// Avery (1). Movies 20 (a state with no position), 21 (half of its 50 minutes), 22 (watched), 23 (a
    /// quarter of the 100-minute cut its state names, half of its 50-minute default), 25 (no state) and 26
    /// (watched). Channel 60 holds videos 61 (unwatched), 62 (43 of 100 seconds) and 63 (watched); 64 none;
    /// 65 only 66 (unwatched); 67 only 68 (watched). Collections 7 (20, 25), 8 (20, 21, 22) and 9 (22, 26).
    /// Playlists 80 (20, 21, 22, collection 8), 85 (YouTube: 62, channel 60, channel 64), 90 (empty), 91
    /// (20), 93 (22) and 95 (music: a song).
    private func library() throws -> Replica {
        try fixture.v1 { db in
            try db.account(1, "Avery")
            for (id, title) in [(20, "Unwatched"), (21, "Partly"), (22, "Watched"), (23, "Cut")] as [(UID, String)] {
                try db.item(id, "movie", title)
            }
            try db.item(25, "movie", "New")
            try db.item(26, "movie", "Seen")
            try db.edition(120, of: 20, ms: 3_000_000)
            try db.edition(121, of: 21, ms: 3_000_000)
            try db.edition(122, of: 22, ms: 3_000_000)
            try db.edition(123, of: 23, ms: 3_000_000)
            try db.edition(124, of: 23, ms: 6_000_000, tag: "Extended")
            try db.watch(20, for: 1)
            try db.watch(21, for: 1, position: 1_500_000)
            try db.watch(22, for: 1, watched: true)
            try db.watch(23, for: 1, position: 1_500_000, edition: 124)
            try db.watch(26, for: 1, watched: true)

            try db.channel(60, "Partly")
            try db.video(61, "Unwatched", channel: 60, durationMs: 100_000)
            try db.video(62, "Partly", channel: 60, durationMs: 100_000)
            try db.video(63, "Watched", channel: 60, durationMs: 100_000)
            try db.channel(64, "Empty")
            try db.channel(65, "Unwatched")
            try db.video(66, "New", channel: 65, durationMs: 100_000)
            try db.channel(67, "Watched")
            try db.video(68, "Seen", channel: 67, durationMs: 100_000)
            try db.watch(62, for: 1, position: 43_000)
            try db.watch(63, for: 1, watched: true)
            try db.watch(68, for: 1, watched: true)

            try db.collection(7, "Unwatched", movies: [20, 25])
            try db.collection(8, "Partly", movies: [20, 21, 22])
            try db.collection(9, "Watched", movies: [22, 26])

            try db.playlist(80, "Mixed")
            try db.entry(81, in: 80, item: 20, rank: "a0")
            try db.entry(82, in: 80, item: 21, rank: "a1")
            try db.entry(83, in: 80, item: 22, rank: "a2")
            try db.entry(84, in: 80, collection: 8, rank: "a3")
            try db.playlist(85, "Videos", kind: "youtube")
            try db.entry(86, in: 85, item: 62, rank: "a0")
            try db.entry(87, in: 85, item: 60, rank: "a1")
            try db.entry(88, in: 85, item: 64, rank: "a2")
            try db.playlist(90, "Empty")
            try db.playlist(91, "Unwatched")
            try db.entry(92, in: 91, item: 20, rank: "a0")
            try db.playlist(93, "Watched")
            try db.entry(94, in: 93, item: 22, rank: "a0")
            try db.artist(40, "Artist")
            try db.album(50, "Album", artist: 40)
            try db.song(30, "Song", album: 50)
            try db.playlist(95, "Songs", kind: "music")
            try db.entry(96, in: 95, item: 30, rank: "a0")
        }
    }

    /// The watchStep `model` carries, as its JSON names it; nil when absent.
    private func step(_ model: some Encodable) throws -> Int? {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model)) as? [String: Any]
        return json?["watchStep"] as? Int
    }

    private func steps<Model: Encodable>(_ models: [Model], by id: (Model) -> UID) throws -> [UID: Int?] {
        Dictionary(uniqueKeysWithValues: try models.map { (id($0), try step($0)) })
    }

    func testAWatchStateStepsByTheRuntimeOfTheEditionItNamesElseTheDefault() async throws {
        let states = try await library().read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM \(ReplicaRows.watchStateTable) WHERE account_id = ?", arguments: [UID.n(1)]
            ).map(ReplicaRows.watchState)
        }
        XCTAssertEqual(
            try steps(states, by: \.itemId),
            [20: 0, 21: 50, 22: 100, 23: 25, 26: 100, 62: 45, 63: 100, 68: 100])
    }

    func testChannelsAndVideosStepAsTheServerAnswersThem() async throws {
        let (channels, empty, videos) = try await library().read { db in
            (
                try YouTubeRows.channels(db, 1), try YouTubeRows.channels(db, 1, id: 64, audience: .open),
                try YouTubeRows.videos(db, 1, .init()).0
            )
        }
        XCTAssertEqual(try steps(channels, by: \.id), [60: 35, 65: 0, 67: 100], "one of three watched, one started")
        XCTAssertEqual(try steps(empty, by: \.id), [64: 100], "a channel with no videos")
        XCTAssertEqual(try steps(videos, by: \.id), [61: 0, 62: 45, 63: 100, 66: 0, 68: 100])
    }

    func testCollectionsStepByTheirMoviesTheProfileMaySee() async throws {
        let collections = try await library().read { try CollectionRows.list($0, profile: 1) }
        XCTAssertEqual(try steps(collections, by: \.id), [7: 0, 8: 35, 9: 100])
    }

    func testPlaylistsStepByTheirPlayOrderAndAMusicOneHasNone() async throws {
        let playlists = try await library().read { try PlaylistRows.playlists($0, profile: 1) }
        XCTAssertEqual(
            try steps(playlists, by: \.id), [80: 35, 85: 25, 90: 100, 91: 0, 93: 100, 95: nil],
            "80 has two of its six rows watched, 85 one of four, and 90 none to watch")
    }

    func testOnePlaylistReadsAsTheListReadsIt() async throws {
        let (listed, each, music, reached) = try await library().read { db in
            let listed = try PlaylistRows.playlists(db, profile: 1)
            return (
                listed, try listed.map { try PlaylistRows.playlist(db, profile: 1, id: $0.id) },
                try PlaylistRows.playlists(db, profile: 1, kind: .music),
                try PlaylistRows.reaches(db, profile: 1, id: 97)
            )
        }
        XCTAssertEqual(listed.map(\.id), [90, 80, 95, 91, 85, 93])
        XCTAssertEqual(each, listed)
        XCTAssertEqual(music, listed.filter { $0.kind == .music })
        XCTAssertFalse(reached, "no such playlist")
    }

    func testOnePlaylistsPlayOrderSearchesItsEntriesRatherThanEveryPlaylists() async throws {
        let plan = try await library().read { db in
            try Row.fetchAll(
                db, sql: "EXPLAIN QUERY PLAN SELECT * FROM \(PlaylistRows.playlistOrderTable) r",
                arguments: ["playlist": UID.n(80)]
            ).map { $0["detail"] as String }
        }
        let shown = plan.joined(separator: "\n")
        let entries = plan.filter { $0.contains("playlist_entry") }
        XCTAssertFalse(entries.contains { $0.hasPrefix("SCAN") }, shown)
        XCTAssertEqual(
            entries.filter { $0.contains("(playlist_id=?)") }.count, 8, "each branch looks its entries up: \(shown)")
    }

    func testEntriesStepAsTitlesOrContainersAndASongHasNone() async throws {
        let (movies, videos, songs) = try await library().read { db in
            (
                try PlaylistRows.entries(db, profile: 1, playlist: 80),
                try PlaylistRows.entries(db, profile: 1, playlist: 85),
                try PlaylistRows.entries(db, profile: 1, playlist: 95)
            )
        }
        XCTAssertEqual(try steps(movies, by: \.id), [81: 0, 82: 50, 83: 100, 84: 35])
        XCTAssertEqual(
            try step(XCTUnwrap(movies.first { $0.id == 84 }?.collection)), 35, "the collection over the entry's rows")
        XCTAssertEqual(try steps(videos, by: \.id), [86: 45, 87: 35, 88: 100], "88's channel has no videos")
        XCTAssertEqual(try step(XCTUnwrap(videos.first { $0.id == 86 }?.video)), 45)
        XCTAssertEqual(try step(XCTUnwrap(videos.first { $0.id == 87 }?.channel)), 35)
        XCTAssertEqual(try step(XCTUnwrap(videos.first { $0.id == 88 }?.channel)), 100)
        XCTAssertEqual(try steps(songs, by: \.id), [96: nil])
    }
}
