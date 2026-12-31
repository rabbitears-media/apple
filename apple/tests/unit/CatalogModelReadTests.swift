import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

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
