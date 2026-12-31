import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

private func session(_ number: Int) -> String { "/playback/sessions/\(UID.n(number))" }

extension MusicPlayerTests {
    private func positionReports() -> [Bool?] {
        transport.sent.filter { $0.method == .put && $0.path == "\(session(1))/position" }.map {
            ((try? JSONSerialization.jsonObject(with: Data($0.body.utf8))) as? [String: Any])?["paused"] as? Bool
        }
    }

    func testAPausedSongReportsOnceAndResumesTheTenSecondReport() async {
        await player.play(Fixtures.songs(1), source: "")
        await player.tick()
        XCTAssertEqual(positionReports(), [false])
        await player.pause()
        await player.tick()
        await player.tick()
        XCTAssertEqual(positionReports(), [false, true], "one report for the pause, none while it lasts")
        await player.resume()
        await player.tick()
        XCTAssertEqual(positionReports(), [false, true, true, false], "resume reports before it plays")
    }

    func testAPauseOrAnInterruptionStopsTheReporterAndResumeStartsIt() async {
        await player.play(Fixtures.songs(1), source: "")
        XCTAssertNotNil(player.reporter)
        await player.pause()
        XCTAssertNil(player.reporter, "a paused song wakes every report interval")
        await player.resume()
        XCTAssertNotNil(player.reporter)
        output.pause()
        await player.interrupted(.began)
        XCTAssertNil(player.reporter)
    }

    func testAnInterruptionReportsThePauseOnceAndTheTicksStayQuiet() async {
        await player.play(Fixtures.songs(1), source: "")
        output.pause()
        await player.interrupted(.began)
        await player.tick()
        await player.interrupted(.began)
        XCTAssertEqual(positionReports(), [true])
    }

    /// A video opening pauses the music while the next song's session is being opened; that song stays paused, and
    /// the pause returns only once its session is open, so the video's, opened after it, is the device's one stream.
    func testAPauseWhileTheNextSongStartsKeepsItPausedAndWaitsForItsSession() async throws {
        await player.play(Fixtures.songs(2), source: "")
        let arrived = expectation(description: "the next song's start is in flight")
        let release = DispatchSemaphore(value: 0)
        let old = transport.respond
        transport.respond = { sent in
            if sent.method == .post {
                arrived.fulfill()
                release.wait()
            }
            return old?(sent)
        }
        let next = Task { await player.songEnded() }
        await fulfillment(of: [arrived], timeout: 5)
        var paused = false
        let pausing = Task {
            await player.pause()
            paused = true
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(paused, "the pause returned while the next song's session was still opening")
        release.signal()
        await pausing.value
        await next.value
        XCTAssertEqual(player.current?.id, 2)
        XCTAssertFalse(player.playing)
        XCTAssertTrue(output.isPaused, "the song that opened plays over the video")
    }

    /// A song that ends once the music is paused, its end already on its way, moves the queue on but opens no
    /// session: the server keeps one stream a device, and that would end the video's.
    func testASongEndingAfterAPauseOpensNoSession() async {
        await player.play(Fixtures.songs(2), source: "")
        await player.pause()
        let opened = { self.transport.sent.filter { $0.method == .post && $0.path == "/playback/sessions" }.count }
        let starts = opened()
        await player.songEnded()
        XCTAssertEqual(opened(), starts, "a session opened while paused")
        XCTAssertEqual(player.current?.id, 2)
        XCTAssertFalse(player.playing)
        await player.resume()
        XCTAssertEqual(opened(), starts + 1, "resume opens the song")
        XCTAssertTrue(player.playing)
    }

    func testAQuietReceiverClockStopsBeatingAndBeatsAgainAsItWakes() async throws {
        await player.play(Fixtures.songs(1), source: "")
        let (cast, channel) = try await castOutput()
        await player.move(to: cast)
        for _ in 0..<250 where channel.loads.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        channel.onStatus?()
        XCTAssertNotNil(player.clock.beats, "the receiver plays")
        player.clock.quiet = true
        XCTAssertNil(player.clock.beats, "nothing here wakes while the app is in the background")
        channel.onStatus?()
        XCTAssertNil(player.clock.beats, "nor does a status heard then start it")
        let quiet = player.clock.beat
        player.clock.quiet = false
        try await until { self.player.clock.beat > quiet + 2 }
        channel.status.state = .paused
        channel.onStatus?()
        XCTAssertNil(player.clock.beats, "a paused receiver beats")
    }
}

extension MusicPlayerTests {
    /// A video opened while the next song's session is opening pauses the music and opens its own session only once
    /// the song's has: the server keeps the device's last stream, so the video's stays.
    func testAVideoOpensItsSessionAfterASongStillOpening() async throws {
        await player.play(Fixtures.songs(2), source: "")
        let arrived = expectation(description: "the next song's start is in flight")
        let release = DispatchSemaphore(value: 0)
        let old = transport.respond
        transport.respond = { sent in
            if sent.method == .post, sent.body.contains("\(UID.n(2))") {
                arrived.fulfill()
                release.wait()
            }
            return old?(sent)
        }
        let opened = {
            self.transport.sent.filter { $0.method == .post && $0.path == "/playback/sessions" }.compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0.body.utf8)) as? [String: Any])?["itemId"] as? String
            }
        }
        let next = Task { await player.songEnded() }
        await fulfillment(of: [arrived], timeout: 5)
        let dune = Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self)
        let video = PlayerModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            endpoint: ServerEndpoint(userInput: "192.168.1.9")!, profileId: 1, item: dune, output: FakeOutput(),
            capabilities: FakeCapabilities())
        let starting = Task { await video.start(PlayRequest(item: dune), after: player) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(opened().last, "\(UID.n(2))", "the video's session opened while the song's was opening")
        release.signal()
        await starting.value
        await next.value
        XCTAssertEqual(opened().suffix(2), ["\(UID.n(2))", "\(UID.n(20))"])
        XCTAssertFalse(player.playing)
    }
}
