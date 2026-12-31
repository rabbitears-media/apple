import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class CatalogModelTests: XCTestCase {
    var fixture: ReplicaFixture!

    override func setUp() { fixture = ReplicaFixture() }
    override func tearDown() { fixture.remove() }

    /// Avery an adult (1), Robin hiding kids' content (2), Kit a kid on
    /// ratings to PG and TV-Y (3), Ash a kid on an allow list of Dune and
    /// Bluey (4), over the same titles; Bluey's tree and a G movie are kids'.
    private func household(_ rows: @escaping (Database) throws -> Void = { _ in }) throws -> Replica {
        try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.account(2, "Robin", hidingKids: true)
            try db.account(3, "Kit", kind: "kid", movies: "PG", tv: "TV-Y")
            try db.account(4, "Ash", kind: "kid", filter: "allow_list")
            try db.allow(20, for: 4)
            try db.allow(30, for: 4)
            try db.item(20, "movie", "Dune", rating: "PG-13")
            try db.item(1, "movie", "Tots", rating: "G")
            try db.item(2, "movie", "Paddington", rating: "PG")
            try db.item(10, "show", "Severance", rating: "TV-MA")
            try db.item(11, "season", "Season 1", parent: 10, season: 1)
            try db.item(12, "episode", "Good News", parent: 11, season: 1, episode: 1)
            try db.item(30, "show", "Bluey", rating: "TV-Y")
            try db.item(31, "season", "Season 1", parent: 30, season: 1)
            try db.item(32, "episode", "Hotel", parent: 31, season: 1, episode: 1)
            try rows(db)
        }
    }

    private let titles: [UID] = [1, 2, 10, 11, 12, 20, 30, 31, 32]

    private func model(
        _ replica: Replica, _ profile: UID, transport: RoutingTransport = RoutingTransport()
    ) -> CatalogModel {
        CatalogModel(
            client: ServerEndpoint.default.client(token: "t", transport: transport), replica: replica,
            profileId: profile)
    }

    private func loaded(_ replica: Replica, _ profile: UID) async -> CatalogModel {
        let model = model(replica, profile)
        await model.load()
        return model
    }

    func testEachProfileReadsWhatItsAudienceSeesAndOnlyItsOwnWatchState() async throws {
        let replica = try household { db in
            try db.watch(2, for: 1, position: 60_000)
            try db.watch(2, for: 3, watched: true)
            try db.watch(20, for: 3, watched: true)
        }
        let avery = await loaded(replica, 1)
        XCTAssertNil(avery.error)
        XCTAssertTrue(avery.loaded)
        XCTAssertEqual(titles.filter { avery.catalog.item($0) != nil }, titles)
        XCTAssertTrue(avery.catalog.isInProgress(2))
        XCTAssertFalse(avery.catalog.isWatched(20), "Kit’s mark is Kit’s")

        let robin = await loaded(replica, 2)
        XCTAssertEqual(robin.catalog.grid(.movie).map(\.id).sorted(), [2, 20])
        XCTAssertEqual(robin.catalog.grid(.show).map(\.id), [10])
        XCTAssertEqual(robin.catalog.grid(.movie, audience: .kids).map(\.id), [1], "held apart for the Kids pill")
        XCTAssertEqual(robin.catalog.episodes(under: 30).map(\.id), [32])

        let kit = await loaded(replica, 3)
        XCTAssertEqual(titles.filter { kit.catalog.item($0) != nil }, [1, 2, 30, 31, 32])
        XCTAssertTrue(kit.catalog.isWatched(2))
        XCTAssertFalse(kit.catalog.isWatched(20), "a mark on what Kit cannot see is not read")

        let ash = await loaded(replica, 4)
        XCTAssertEqual(titles.filter { ash.catalog.item($0) != nil }, [20, 30, 31, 32])
    }

    func testBeforeTheFirstSnapshotNothingIsLoadedAndNothingIsWrong() async throws {
        let model = model(try fixture.open(), 1)
        await model.load()
        XCTAssertFalse(model.loaded)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.revision, 0)
    }

    func testAReplicaThatFailsToReadShowsAPlainMessageNotItsSQL() async throws {
        let replica = try household { db in try db.execute(sql: "DROP TABLE watch_state") }
        let model = await loaded(replica, 1)
        XCTAssertEqual(model.error, "Something went wrong.")
        XCTAssertEqual(
            AppError.from(ActionQueue.WatchRefusal.notFound).localizedDescription, "That title is no longer available.",
            "an error written for people keeps its words")
    }

    func testAMarkShowsAtOnceAndIsQueuedForTheServerAndAShowIsOneBatch() async throws {
        let replica = try household()
        let model = model(replica, 1)
        await model.load()
        await model.setWatched(true, for: try XCTUnwrap(model.catalog.item(20)))
        await model.setWatched(true, for: try XCTUnwrap(model.catalog.item(10)))
        XCTAssertNil(model.error)
        XCTAssertTrue(model.catalog.isWatched(20))
        XCTAssertTrue(model.catalog.isWatched(12))
        let queued = try await replica.read {
            try String.fetchAll($0, sql: "SELECT operation_id || ' ' || path FROM queue.action ORDER BY seq")
        }
        XCTAssertEqual(
            queued,
            [
                "putWatchState /profiles/\(UID.n(1))/watch-state/\(UID.n(20))",
                "putWatchStates /profiles/\(UID.n(1))/watch-state/batch",
            ])

        let empty = ReplicaFixture()
        defer { empty.remove() }
        let unread = self.model(try empty.open(), 1)
        await unread.setWatched(true, for: try XCTUnwrap(model.catalog.item(20)))
        XCTAssertNotNil(unread.error, "nothing to mark before the first snapshot")
    }

    func testADismissedTitleLeavesInProgressAtOnceAndStaysWatched() async throws {
        let replica = try household { try $0.watch(20, for: 1, position: 60_000, watched: true) }
        let model = await loaded(replica, 1)
        XCTAssertTrue(model.catalog.isInProgress(20))
        await model.dismiss(try XCTUnwrap(model.catalog.item(20)))
        XCTAssertNil(model.error)
        XCTAssertFalse(model.catalog.isInProgress(20))
        XCTAssertTrue(model.catalog.isWatched(20))
        let queued = try await replica.read {
            try String.fetchAll($0, sql: "SELECT operation_id || ' ' || method || ' ' || path FROM queue.action")
        }
        XCTAssertEqual(queued.count, 1)
        XCTAssertTrue(
            queued[0].hasPrefix("dismissWatchState DELETE /profiles/\(UID.n(1))/watch-state/\(UID.n(20))/position?at="),
            queued[0])
    }

    func testAfterPlayTheReplicasWatchStateStandsAndOneGoneIsForgotten() async throws {
        let replica = try household { try $0.watch(20, for: 1, position: 60_000) }
        let model = await loaded(replica, 1)
        XCTAssertTrue(model.catalog.isInProgress(20))
        try await replica.seed {
            try $0.execute(sql: "UPDATE watch_state SET position_ms = 0, watched = 1 WHERE account_id = \(sqlID(1))")
        }
        await model.refreshWatchState(20)
        XCTAssertTrue(model.catalog.isWatched(20))
        XCTAssertFalse(model.catalog.isInProgress(20))
        try await replica.seed { try $0.execute(sql: "DELETE FROM watch_state") }
        await model.refreshWatchState(20)
        XCTAssertFalse(model.catalog.isWatched(20))
    }

    func testAWatchChangePatchesOnlyTheStatesItNamesAndEverythingRereadsThemAll() async throws {
        let replica = try household { db in
            try db.watch(20, for: 1, watched: true)
            try db.watch(2, for: 1, position: 60_000)
        }
        let model = await loaded(replica, 1)
        try await replica.seed { db in
            try db.execute(sql: "DELETE FROM watch_state WHERE item_id = \(sqlID(20))")
            try db.watch(1, for: 1, watched: true)
            try db.execute(sql: "UPDATE watch_state SET position_ms = 0 WHERE item_id = \(sqlID(2))")
            try db.watch(12, for: 2, watched: true)
        }

        await model.heard(.watched([20, 1], of: 1))
        XCTAssertFalse(model.catalog.isWatched(20), "a state deleted is forgotten")
        XCTAssertTrue(model.catalog.isWatched(1))
        XCTAssertTrue(model.catalog.isInProgress(2), "a state the change does not name is not read")

        await model.heard(Replica.Change(group: .watched, scope: .all))
        XCTAssertFalse(model.catalog.isInProgress(2))
        XCTAssertFalse(model.catalog.isWatched(12), "Robin’s mark is Robin’s")
        let full = await loaded(replica, 1)
        XCTAssertEqual(model.catalog.watch, full.catalog.watch, "as a whole read has them")

        try await replica.seed { try $0.item(40, "movie", "Flow", rating: "PG") }
        await model.heard(Replica.Change(group: .playlists, scope: .all))
        XCTAssertNil(model.catalog.item(40))
        await model.heard(Replica.Change(group: .library, scope: .all))
        XCTAssertNotNil(model.catalog.item(40))
    }

    func testPlayabilitySendsThePlayersSnapshotAndReadsTheVerdict() async throws {
        let playability = "POST /items/\(UID.n(20))/playability"
        let transport = RoutingTransport([
            playability: (
                .ok,
                #"{"verdict":"video_transcode","negotiated":{"verdict":"video_transcode","width":1920,"#
                    + #""height":1080,"bitrate":8000000,"encoder":"hardware"}}"#
            )
        ])
        let model = CatalogModel(client: ServerEndpoint.default.client(token: "t", transport: transport), profileId: 2)
        let facts = FakeCapabilities().current
        let result = await model.playability(20, facts: facts, server: .default)
        XCTAssertEqual(result?.verdict, .videoTranscode)
        XCTAssertEqual(Format.playability(try XCTUnwrap(result?.verdict)), "Transcode on this device")
        XCTAssertEqual(Format.playability(.directPlay), "Direct play on this device")
        let sent = Fixtures.decode(
            try XCTUnwrap(transport.body(.post, "/items/\(UID.n(20))/playability")), as: CapabilitySnapshot.self)
        XCTAssertEqual(sent, CapabilitySnapshotBuilder.snapshot(facts, server: .default, maxBitrate: nil))
        transport.routes[playability] = (.conflict, Fixtures.error("conflict"))
        let none = await model.playability(20, facts: facts, server: .default)
        XCTAssertNil(none)
    }

    func testSearchReadsTheReplicaAsTheProfileBrowses() async throws {
        let replica = try household { db in
            try db.item(21, "movie", "Dune Two", rating: "G")
            try db.item(22, "movie", "Paddington Dune", rating: "PG")
            try db.item(33, "show", "Dune Show", rating: "TV-Y")
            try db.execute(
                sql: """
                    UPDATE item_metadata SET title = 'Dune Day' WHERE item_id = \(sqlID(32));
                    INSERT INTO person(id, tmdb_id, name, profile_path, headshot_url)
                        VALUES (\(sqlID(5)), 99, 'Denis Dune', NULL, NULL),
                        (\(sqlID(6)), 98, 'Dune Extra', '/x.jpg', '/api/v2/artwork/w185/x.jpg'),
                        (\(sqlID(7)), NULL, 'Dune Local', NULL, NULL);
                    INSERT INTO credit(id, item_id, person_id, kind)
                        VALUES (\(sqlID(1)), \(sqlID(20)), \(sqlID(5)), 'crew'),
                            (\(sqlID(2)), \(sqlID(30)), \(sqlID(6)), 'cast');
                    """)
            try db.library(3, "music")
            try db.library(4, "youtube")
            try db.artist(40, "Sand Dune")
            try db.album(41, "Dunes", artist: 40)
            try db.song(42, "Dune Song", album: 41, track: 1)
            try db.song(43, "Sand Song", album: 41, track: 2)
            try db.channel(50, "Arid Dune")
            try db.channel(51, "Dune Works")
            try db.video(52, "Dune walk", channel: 50)
            try db.video(53, "A dune walk", channel: 51)
            try db.channel(54, "Dune Empty")
        }
        let transport = RoutingTransport()
        let avery = model(replica, 1, transport: transport)
        let empty = await avery.search("  ")
        XCTAssertEqual(empty, .empty)
        XCTAssertTrue(transport.sent.isEmpty)

        let searched = await avery.search(" dune ")
        let found = try XCTUnwrap(searched)
        XCTAssertEqual(found.movies.map(\.id), [20, 21, 22], "those starting with it first")
        XCTAssertEqual(found.shows.map(\.id), [33])
        XCTAssertEqual(found.episodes.map(\.id), [32])
        XCTAssertEqual(found.people.map(\.id), [6, 7, 5])
        XCTAssertEqual(found.people.map(\.headshotUrl), ["/api/v2/artwork/w185/x.jpg", nil, nil])
        XCTAssertEqual(found.artists.map(\.id), [40])
        XCTAssertEqual(found.albums.map(\.id), [41])
        XCTAssertEqual(found.songs.map(\.id), [42])
        XCTAssertEqual(found.channels.map(\.id), [51, 50], "a channel with no videos is not listed")
        XCTAssertEqual(found.videos.map(\.id), [52, 53], "those starting with it first, not the newest")
        XCTAssertEqual(found.sections, [.movies, .tv, .songs, .albums, .artists, .videos, .channels, .people])
        let limited = await avery.search("dune", limit: 1)
        let one = try XCTUnwrap(limited)
        XCTAssertEqual(one.movies.map(\.id) + one.people.map(\.id), [20, 6], "the first of each")
        XCTAssertEqual(one.channels.map(\.id), [51])
        XCTAssertEqual(one.videos.map(\.id), [52])
        XCTAssertTrue(transport.sent.isEmpty, "the server’s search is not asked")

        let kit = model(replica, 3, transport: transport)
        let kidsSearched = await kit.search("dune", limit: 1)
        let kids = try XCTUnwrap(kidsSearched)
        XCTAssertEqual(kids.movies.map(\.id), [21], "Dune is PG-13, and one each")
        XCTAssertEqual(kids.shows.map(\.id), [33])
        XCTAssertEqual(kids.people.map(\.id), [6], "only those credited on what Kit sees")

        let unread = await model(Replica(directory: Fixtures.replicas), 1, transport: transport).search("dune")
        XCTAssertNil(unread)
    }

    func testTheAudienceIsMarkedThenLeftToTheRatingThroughTheQueue() async throws {
        let replica = try household()
        let model = await loaded(replica, 2)
        let item = try XCTUnwrap(model.catalog.item(20))
        await model.setAudience(.kids, for: item)
        XCTAssertEqual(model.catalog.item(20)?.kidsContent, true)
        XCTAssertEqual(model.catalog.item(20)?.audience?.value1, .kids)
        XCTAssertEqual(model.catalog.item(20)?.shownAudience?.value1, .kids)
        let pill = model.catalog.grid(.movie, audience: .kids).map(\.id)
        XCTAssertEqual(pill.sorted(), [1, 20], "Robin’s Kids pill holds it now")
        await model.setAudience(.everyone, for: item)
        XCTAssertEqual(model.catalog.item(20)?.kidsContent, false, "for everyone is not kids’ content")
        XCTAssertEqual(model.catalog.item(20)?.audience?.value1, .everyone)
        XCTAssertEqual(model.catalog.item(20)?.shownAudience?.value1, .everyone)
        await model.setAudience(nil, for: item)
        XCTAssertEqual(model.catalog.item(20)?.kidsContent, false)
        XCTAssertNil(model.catalog.item(20)?.audience)
        XCTAssertEqual(model.catalog.item(20)?.shownAudience?.value1, .everyone, "PG-13 again, as the rating says")
        XCTAssertNil(model.error)
        let queued = try await replica.read {
            try String.fetchAll($0, sql: "SELECT operation_id || ' ' || path FROM queue.action ORDER BY seq")
        }
        XCTAssertEqual(
            queued,
            [
                "setAudience /items/\(UID.n(20))/audience", "setAudience /items/\(UID.n(20))/audience",
                "clearAudience /items/\(UID.n(20))/audience",
            ])
    }

    func testCreditsAndAPersonsTitlesAsTheProfileSeesThem() async throws {
        let replica = try household { db in
            try db.item(21, "movie", "Arrakis", rating: "PG")
            try db.person(5, "Zendaya", tmdb: 50, profilePath: "/z.jpg", headshot: ArtworkTests.address("z"))
            try db.person(6, "Denis Villeneuve", tmdb: 60)
            try db.person(7, "Nobody Credited", tmdb: 70)
            try db.credit(1, item: 20, person: 6, kind: "crew", position: 0, job: "Director")
            try db.credit(2, item: 20, person: 5, kind: "cast", position: 1, character: "Chani")
            try db.credit(3, item: 20, person: 7, kind: "cast", position: 0, character: "")
            try db.credit(4, item: 21, person: 5, kind: "cast", position: 0, character: "Herself")
        }
        let avery = model(replica, 1)
        let loaded = await avery.credits(20)
        let credits = try XCTUnwrap(loaded)
        XCTAssertEqual(credits.cast.map(\.personId), [7, 5], "billing order")
        XCTAssertEqual(credits.cast.map(\.character), [nil, "Chani"])
        XCTAssertEqual(credits.cast.last?.profilePath, "/z.jpg")
        XCTAssertEqual(credits.cast.map(\.headshotUrl), [nil, ArtworkTests.address("z")])
        XCTAssertEqual(credits.crew.map(\.job), ["Director"])
        let found = await avery.person(5)
        XCTAssertEqual(found?.0.name, "Zendaya")
        XCTAssertEqual(found?.0.tmdbId, 50)
        XCTAssertEqual(found?.0.headshotUrl, ArtworkTests.address("z"))
        XCTAssertEqual(found?.1.map(\.id), [21, 20], "by title")

        let kit = model(replica, 3)
        let kidCredits = await kit.credits(20)
        XCTAssertNil(kidCredits, "Dune is past Kit’s ceiling")
        let kidFound = await kit.person(5)
        XCTAssertEqual(kidFound?.1.map(\.id), [21])
        let unseen = await kit.person(6)
        XCTAssertNil(unseen, "credited only on what Kit may not see")
    }
}

extension CatalogModelTests {
    func testAMarkADismissalAndAPlaysEndMadeHereEachMoveMarksAndAChangeHeardDoesNot() async throws {
        let replica = try household { try $0.watch(20, for: 1, position: 60_000) }
        let model = await loaded(replica, 1)
        let dune = try XCTUnwrap(model.catalog.item(20))
        await model.heard(.watched([20], of: 1))
        XCTAssertEqual(model.marks, 0)

        await model.setWatched(true, for: dune)
        XCTAssertEqual(model.marks, 1)
        XCTAssertTrue(model.catalog.isWatched(20), "held before it moves")
        await model.dismiss(dune)
        await model.setWatched(false, for: [dune])
        await model.refreshWatchState(20)
        XCTAssertEqual(model.marks, 4)
    }

    /// A channel counts its videos the profile browses; a playlist its play order's rows the profile
    /// browses, a show expanded to its episodes; one started is 5 even with nothing watched.
    func testChannelsAndPlaylistsStepByTheTitlesTheProfileBrowses() async throws {
        let replica = try household { db in
            try db.channel(60, "Kids Channel", audience: .kids)
            try db.video(61, "One", channel: 60)
            try db.video(62, "Two", channel: 60)
            try db.channel(70, "Grown-up Channel")
            try db.video(71, "Late", channel: 70)
            try db.watch(61, for: 3, position: 1000)
            try db.watch(61, for: 1, watched: true)
            try db.watch(71, for: 3, watched: true)
            for id in [12, 20, 32, 61, 62, 71] as [UID] { try db.playable(id) }
            try db.playlist(80, "Mix")
            try db.entry(81, in: 80, item: 20, rank: "a0")
            try db.entry(82, in: 80, item: 30, rank: "a1")
            try db.entry(83, in: 80, item: 10, rank: "a2")
            try db.share(80, with: 3, "read")
            try db.playlist(90, "Songs", kind: "music")
            try db.watch(20, for: 1, watched: true)
            try db.watch(32, for: 3, position: 5000)
        }
        let avery = await loaded(replica, 1)
        XCTAssertEqual(avery.catalog.members(of: 60), [61, 62])
        XCTAssertEqual(avery.catalog.watchStep(channel: 60).percent, 50)
        XCTAssertEqual(avery.catalog.members(of: 80), [20, 32, 12])
        XCTAssertEqual(avery.catalog.members(of: 90), [], "a music playlist has no step")

        let kit = await loaded(replica, 3)
        XCTAssertEqual(kit.catalog.members(of: 70), [], "a video Kit may not browse is not counted")
        XCTAssertEqual(kit.catalog.watchStep(channel: 70), .watched)
        XCTAssertEqual(kit.catalog.watchStep(channel: 60).percent, 5, "started, none watched")
        XCTAssertEqual(kit.catalog.members(of: 80), [32], "only Bluey's episode is Kit's to see")
        XCTAssertEqual(kit.catalog.watchStep(channel: 80).percent, 5)

        try await replica.seed { try $0.entry(84, in: 80, item: 2, rank: "a3") }
        try await replica.seed { try $0.playable(2) }
        await kit.heard(Replica.Change(group: .playlists, scope: .all))
        XCTAssertEqual(kit.catalog.members(of: 80), [32, 2], "a playlist change rereads the titles")
    }

    func testAWatchStateReadByItemIsReadOnlyWhereTheProfileMaySeeIt() async throws {
        let replica = try household()
        let kit = await loaded(replica, 3)
        let played = await loaded(replica, 3)
        let robin = await loaded(replica, 2)
        try await replica.seed { db in
            for item: UID in [20, 2] { try db.watch(item, for: 3, watched: true) }
            try db.watch(1, for: 2, watched: true)
        }
        await kit.heard(.watched([20, 2], of: 3))
        XCTAssertEqual(kit.catalog.watch.keys.sorted(), [2], "Dune is past Kit’s ceiling")
        for item: UID in [20, 2] { await played.refreshWatchState(item) }
        XCTAssertEqual(played.catalog.watch.keys.sorted(), [2])
        await robin.heard(.watched([1], of: 2))
        XCTAssertNil(robin.catalog.watch[1], "Tots is kids’, out of Robin’s browsing")
        await robin.refreshWatchState(1)
        XCTAssertNotNil(robin.catalog.watch[1], "yet Robin may open it")
    }

    func testAWatchStateReadByItemLooksTheItemUpRatherThanPassingOverTheLibrary() async throws {
        let replica = try household()
        let plans = try await replica.read { db in
            let (profile, item): (UID, UID) = (3, 20)
            let queries: [(String, StatementArguments)] = [
                (CatalogModel.namedWatchSQL, [profile, profile, ReplicaRows.json([item])]),
                (CatalogModel.openWatchSQL, [profile, item, profile]),
            ]
            return try queries.map { sql, arguments in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: arguments)
                    .map { $0["detail"] as String }
            }
        }
        for plan in plans {
            let shown = plan.joined(separator: "\n")
            XCTAssertFalse(plan.contains("SCAN item"), shown)
            XCTAssertTrue(plan.contains("SEARCH item USING INDEX sqlite_autoindex_item_1 (id=?)"), shown)
        }
    }

    func testAVisibilityCheckOfOneItemLooksItUpRatherThanPassingOverTheLibrary() async throws {
        let replica = try household()
        let plans = try await replica.read { db in
            let queries: [(String, StatementArguments)] = [
                ("SELECT 1 FROM item i WHERE i.id = ? AND \(ReplicaRows.seen("i.id"))", [20, 3]),
                ("SELECT 1 FROM item i WHERE i.id = ? AND \(ReplicaRows.browsed("i.id"))", [20, 3]),
                (
                    "SELECT 1 FROM item i WHERE i.id = :item AND \(PlaylistRows.seen("i.id"))",
                    ["item": 20, "profile": 3]
                ),
            ]
            return try queries.map { sql, arguments in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: arguments)
                    .map { $0["detail"] as String }
            }
        }
        for plan in plans {
            let shown = plan.joined(separator: "\n")
            XCTAssertFalse(plan.contains("SCAN item"), shown)
            XCTAssertTrue(plan.contains("SEARCH item USING INDEX sqlite_autoindex_item_1 (id=?)"), shown)
        }
    }
}

/// A commit reads the catalog again only when it changed what the catalog reads.
extension CatalogModelTests {
    func testAChangeOnlyToRowsTheCatalogDoesNotReadLeavesItUnread() async throws {
        let replica = try household()
        let model = await loaded(replica, 1)
        let read = model.revision
        await model.heard(rows(.library, ["track": [key(7)], "chapter": [key(8)], "holiday_date": [key(9)]]))
        await model.heard(rows(.library, ["smart_list": [key(5)]]))
        await model.heard(
            rows(.household, ["friend_request": [key(9)], "profile_offer_in": [key(8)], "home_row": [key(1)]]))
        XCTAssertEqual(model.revision, read)

        await model.heard(rows(.library, ["track": [key(7)], "media_file": [key(6)]]))
        XCTAssertEqual(model.revision, read + 1, "a file going missing makes its title unavailable")
        await model.heard(rows(.household, ["account": [key(1)]]))
        XCTAssertEqual(model.revision, read + 2, "Hide kids' content changes what the profile browses")
        await model.heard(rows(.library, ["occasion_item": [key(4, 20)]]))
        XCTAssertEqual(model.revision, read + 3, "an occasion's page reads its titles again on the catalog's revision")
    }

    func testABatchReadsTheCatalogOnceForAllItsLibraryAndProfileChanges() async throws {
        let replica = try household()
        let model = await loaded(replica, 1)
        let read = model.revision
        try await replica.seed { db in
            try db.item(40, "movie", "Flow", rating: "PG")
            try db.watch(2, for: 1, position: 60_000)
        }
        await model.heard([
            rows(.library, ["item": [key(40)]]), rows(.household, ["account": [key(1)]]),
            rows(.library, ["item": [key(41)]]), .watched([2], of: 1),
        ])
        XCTAssertEqual(model.revision, read + 1)
        XCTAssertNotNil(model.catalog.item(40))
        XCTAssertTrue(model.catalog.isInProgress(2), "the whole read takes the watch states too")

        try await replica.seed { try $0.watch(20, for: 1, watched: true) }
        await model.heard([rows(.library, ["track": [key(7)]]), .watched([20], of: 1)])
        XCTAssertEqual(model.revision, read + 1)
        XCTAssertTrue(model.catalog.isWatched(20), "with nothing to read whole, each change is taken as it names")
    }
}
