import Foundation
import Observation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A player whose state the test sets.
@MainActor
@Observable
private final class StandInPlayer: PlaysHere {
    var playingHere: (item: UID, positionMs: Int64)?
}

/// While an item plays on this device, the watch changes its own reports
/// echo wait, and come back as one when it stops playing here.
@MainActor
final class PlaybackEchoTests: XCTestCase {
    private let settled = PlaybackEcho.settledMs

    private func watched(_ keys: Replica.Key...) -> Replica.Change { rows(.watched, ["watch_state": Set(keys)]) }

    /// The first `count` changes `live` yields from now.
    private func next(_ count: Int, of live: LiveFeed) -> Task<[Replica.Change], Never> {
        let stream = live.changes()
        return Task {
            var changes: [Replica.Change] = []
            for await change in stream {
                changes.append(change)
                if changes.count == count { break }
            }
            return changes
        }
    }

    func testAReportPassesUntilSettledAndTheFirstPastItThenTheRestWait() {
        var echo = PlaybackEcho()
        _ = echo.play(20)
        let report = watched(key(1, 20))
        let positions: [Int64] = [3_000, 12_000, settled + 7_000, settled + 17_000, settled + 27_000]
        XCTAssertEqual(
            positions.map { echo.passes(report, at: $0) }, [true, true, true, false, false],
            "one under 5 s keeps no resume point and one under a report interval past it may yet bring it")
    }

    func testAnItemResumedPastTheSettledPositionPassesItsFirstChangeOnly() {
        var echo = PlaybackEcho()
        _ = echo.play(20)
        let report = watched(key(1, 20))
        XCTAssertEqual([2_700_000, 2_710_000].map { echo.passes(report, at: $0) }, [true, false])
    }

    func testWhatWaitedComesBackAsOneChangeOfEveryKeyOnceWhenTheItemStopsOrAnotherPlays() {
        var echo = PlaybackEcho()
        _ = echo.play(20)
        _ = echo.passes(watched(key(1, 20)), at: settled)
        XCTAssertFalse(echo.passes(watched(key(1, 20)), at: settled))
        XCTAssertFalse(echo.passes(watched(key(2, 20)), at: settled))
        XCTAssertNil(echo.play(20), "the same item playing on releases nothing")
        XCTAssertEqual(echo.play(nil), watched(key(1, 20), key(2, 20)))
        XCTAssertNil(echo.play(nil))

        _ = echo.play(20)
        _ = echo.passes(watched(key(1, 20)), at: settled)
        XCTAssertFalse(echo.passes(watched(key(1, 20)), at: settled))
        XCTAssertEqual(echo.play(21), watched(key(1, 20)))
        XCTAssertTrue(echo.passes(watched(key(1, 21)), at: settled), "the next item starts afresh")
    }

    func testNothingHeldReleasesNothing() {
        var echo = PlaybackEcho()
        XCTAssertNil(echo.play(20))
        XCTAssertTrue(echo.passes(watched(key(1, 20)), at: settled))
        XCTAssertNil(echo.play(nil))
    }

    func testEveryChangeButTheItemsOwnReportPasses() {
        var echo = PlaybackEcho()
        XCTAssertTrue(echo.passes(watched(key(1, 20)), at: settled), "nothing plays here")
        _ = echo.play(20)
        _ = echo.passes(watched(key(1, 20)), at: settled)
        let others = [
            watched(key(1, 21)),
            watched(key(1, 20), key(1, 21)),
            rows(.watched, ["watch_state": [key(1, 20)], "playlist_progress": [key(1, 5)]]),
            rows(.watched, ["playlist_progress": [key(1, 5)]]),
            Replica.Change(group: .watched, scope: .all),
            rows(.playlists, ["playlist": [key(20)]]),
        ]
        XCTAssertEqual(others.map { echo.passes($0, at: settled) }, Array(repeating: true, count: others.count))
        XCTAssertNil(echo.play(nil), "nothing of them waited")
    }

    func testAWaitingEchoMovesNoCountAndReachesNoWatcherWhileEverythingElseDoes() async {
        let live = LiveFeed()
        let player = StandInPlayer()
        player.playingHere = (20, settled)
        live.follow(player)
        let mixed = watched(key(1, 20), key(1, 21))
        let heard = next(5, of: live)

        live.changed(watched(key(1, 20)), heardBy: 1)
        live.changed(watched(key(1, 20)), heardBy: 1)
        XCTAssertEqual(live.watched, 1)
        XCTAssertFalse(live.watchChanged([20], since: 1))
        live.changed(watched(key(2, 20)), heardBy: 1)
        live.changed(watched(key(1, 21)), heardBy: 1)
        live.changed(mixed, heardBy: 1)
        live.changed(Replica.Change(group: .watched, scope: .all), heardBy: 1)
        live.changed(rows(.playlists, ["playlist": [key(5)]]), heardBy: 1)

        let changes = await heard.value
        XCTAssertEqual(
            changes,
            [
                watched(key(1, 20)), watched(key(1, 21)), mixed, Replica.Change(group: .watched, scope: .all),
                rows(.playlists, ["playlist": [key(5)]]),
            ], "another profile's row still reaches nothing")
        XCTAssertEqual(live.watched, 4)
        XCTAssertEqual(live.playlists, 1)
    }

    func testAnotherPlayerStoppingLeavesWhatPlaysHereHeld() async throws {
        let live = LiveFeed()
        let (video, music) = (StandInPlayer(), StandInPlayer())
        music.playingHere = (1, settled)
        live.follow(music)
        video.playingHere = (20, settled)
        live.follow(video)
        music.playingHere = nil
        // As its own observation does on its next turn.
        live.follow(music)
        live.changed(watched(key(1, 20)), heardBy: 1)
        live.changed(watched(key(1, 20)), heardBy: 1)
        XCTAssertEqual(live.watched, 1, "the video's echo still waits")

        video.playingHere = (21, 0)
        try await until { live.watched == 2 }
        XCTAssertTrue(live.watchChanged([20], since: 1))
    }

    /// Dune, item 20, played by profile 2 on the fake output: its pause and its stop each release what waited.
    func testAPlayerPausingOrStoppingReleasesItsEchoAsOneChange() async throws {
        let transport = RoutingTransport([
            "POST /playback/sessions": (.created, Fixtures.stream(position: 90_000)),
            "PUT /playback/sessions/\(UID.n(7))/position": (.noContent, ""),
            "DELETE /playback/sessions/\(UID.n(7))": (.noContent, ""),
        ])
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let output = FakeOutput()
        let model = PlayerModel(
            client: server.client(token: "t", transport: transport), endpoint: server, profileId: 2,
            item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self), output: output,
            capabilities: FakeCapabilities())
        let live = LiveFeed()
        live.follow(model)
        output.positionMs = 90_000
        await model.start()
        let report = watched(key(2, 20))
        let heard = next(4, of: live)

        try await until("the player plays") { live.echo.item == 20 }
        live.changed(report, heardBy: 2)
        live.changed(report, heardBy: 2)
        live.changed(report, heardBy: 2)
        XCTAssertEqual(live.watched, 1)
        output.pause()
        try await until("the pause releases") { live.watched == 2 }

        output.play()
        try await until("it plays again") { live.echo.item == 20 }
        live.changed(report, heardBy: 2)
        live.changed(report, heardBy: 2)
        XCTAssertEqual(live.watched, 3)
        await model.stop()
        try await until("the stop releases") { live.watched == 4 }
        let changes = await heard.value
        XCTAssertEqual(changes, [report, report, report, report], "each release is one change of the key held")
    }

    func testTheNextSongReleasesWhatTheLastOneHeld() async throws {
        let transport = RoutingTransport()
        transport.respond = { sent in
            switch (sent.method, sent.path) {
            case (.post, "/playback/sessions"):
                let body = (try? JSONSerialization.jsonObject(with: Data(sent.body.utf8))) as? [String: Any]
                return (.created, Fixtures.audioStream(UID(body?["itemId"] as? String ?? "") ?? 0))
            case (.delete, _), (.put, _): return (.noContent, "")
            default: return nil
            }
        }
        let server = ServerEndpoint(userInput: "192.168.1.9")!
        let output = FakeAudioOutput()
        let player = MusicPlayer(
            client: server.client(token: "t", transport: transport), endpoint: server, profileId: 1, output: output,
            capabilities: FakeCapabilities(), activateSession: {})
        let live = LiveFeed()
        live.follow(player)
        output.positionMs = settled
        await player.play(Fixtures.songs(2), source: "In Rainbows")
        let first = watched(key(1, 1))

        try await until("the song plays") { live.echo.item == 1 }
        live.changed(first, heardBy: 1)
        live.changed(first, heardBy: 1)
        XCTAssertEqual(live.watched, 1)
        await player.next()
        try await until("the next song releases") { live.watched == 2 }
        XCTAssertTrue(live.watchChanged([1], since: 1))
    }
}
