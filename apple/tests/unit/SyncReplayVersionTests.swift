import Foundation
import XCTest

@testable import RabbitEarsKit

/// A server whose newest API is older than this build's is read on; one older than the replay version is
/// named as behind, since it refuses the queue.
extension SyncEngineTests {
    func testAServerOlderThanTheReplayVersionIsStillReadAndNamedAsBehind() async throws {
        for apiMax in ["0.20.10", "0.57.9"] {
            try adopt(version: 5, titles: ["Antenna"])
            changes { _ in
                (
                    .ok,
                    SyncFixture.diff(
                        version: 8, tables: [Self.movie(3, "Dish")],
                        ranges: SyncFixture.ranges(apiMin: "0.9.0", apiMax: apiMax))
                )
            }
            let engine = engine()

            try await engine.catchUp()

            XCTAssertFalse(engine.unsupported, apiMax)
            XCTAssertTrue(engine.serverBehind, apiMax)
            try await expectRows("SELECT id FROM item ORDER BY id", ["1", "3"], apiMax)
            try await expectState(["8 nil"])
        }
    }

    func testAServerAsOldAsTheReplayVersionIsNotBehind() async throws {
        try adopt(version: 5, titles: ["Antenna"])
        changes { _ in
            (.ok, SyncFixture.diff(version: 8, ranges: SyncFixture.ranges(apiMax: ActionQueue.replayVersion)))
        }
        let engine = engine()

        try await engine.catchUp()

        XCTAssertFalse(engine.unsupported)
        XCTAssertFalse(engine.serverBehind)
        try await expectState(["8 nil"])
    }

    /// Its queue cannot empty, so the pass ends instead of flushing again for every page it drops.
    func testAPassOverAServerThatRefusesTheQueueEndsWithThePageDropped() async throws {
        try adopt(version: 5, titles: ["Antenna"])
        try await replica.seed { try $0.execute(sql: ReplicaFixture.enqueue("a")) }
        changes { _ in
            (
                .ok,
                SyncFixture.diff(
                    version: 8, tables: [Self.movie(3, "Dish")],
                    ranges: SyncFixture.ranges(apiMin: "0.9.0", apiMax: "0.50.0"))
            )
        }

        try await engine().catchUp()

        let flushes = await calls.flushes
        XCTAssertEqual(flushes, 1)
        try await expectRows("SELECT id FROM item ORDER BY id", ["1"])
        try await expectState(["5 nil"])
    }
}

/// A newer server's page is read for what this build knows of it.
extension SyncEngineTests {
    func testAPageNamingATableOrColumnTheReplicaLacksAppliesTheRest() async throws {
        let id = SyncFixture.id
        try adopt(version: 5, titles: ["Antenna"])
        changes { _ in
            (
                .ok,
                SyncFixture.diff(
                    version: 8,
                    tables: [
                        .init("item", #"["id","kind","parsed_title","path"]"#, #"[[\#(id(3)),"movie","Dish","/x"]]"#),
                        .init("secret", #"["id"]"#, "[[\(id(1))]]"),
                    ], tombstones: [("secret", "[[\(id(1))]]"), ("action", "[[1]]")])
            )
        }

        try await engine().catchUp()

        try await expectRows("SELECT parsed_title FROM item ORDER BY id", ["Antenna", "Dish"])
        try await expectState(["8 nil"])
    }
}
