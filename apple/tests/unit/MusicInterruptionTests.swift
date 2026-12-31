import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension MusicPlayerTests {
    func testAnInterruptionPausesAndItsEndResumesOnlyWhatWasPlaying() async {
        await player.play(Fixtures.songs(2), source: "")
        output.pause()
        await player.interrupted(.began)
        XCTAssertFalse(player.playing)
        XCTAssertEqual(center.shown.last??.playing, false)
        await player.toggle()
        XCTAssertTrue(player.playing, "one tap plays again after a call")
        XCTAssertFalse(output.isPaused)

        await player.interrupted(.began)
        await player.interrupted(.ended(shouldResume: true))
        XCTAssertTrue(player.playing)
        await player.pause()
        await player.interrupted(.began)
        await player.interrupted(.ended(shouldResume: true))
        XCTAssertFalse(player.playing, "a song paused before the call stays paused")
    }

    func testAPauseDuringAnInterruptionHoldsWhenTheSystemSaysResume() async {
        await player.play(Fixtures.songs(1), source: "")
        output.pause()
        await player.interrupted(.began)
        await player.handle(.pause)
        await player.interrupted(.ended(shouldResume: true))
        XCTAssertFalse(player.playing)
        XCTAssertTrue(output.isPaused)
    }

    func testAnInterruptionTheSystemSaysNotToResumeIsForgotten() async {
        await player.play(Fixtures.songs(1), source: "")
        output.pause()
        await player.interrupted(.began)
        await player.interrupted(.ended(shouldResume: false))
        XCTAssertFalse(player.playing)
        await player.interrupted(.ended(shouldResume: true))
        XCTAssertFalse(player.playing, "a later recommendation ends no interruption of this song")
        XCTAssertTrue(output.isPaused)
    }

    func testNowPlayingStopsTheClockWhenTheSystemPausesTheOutput() async {
        await player.play(Fixtures.songs(1), source: "")
        XCTAssertEqual(center.shown.last??.playing, true)
        output.positionMs = 61_000
        output.pause()
        output.onPlayingChange?()
        XCTAssertEqual(center.shown.last??.elapsedMs, 61_000)
        XCTAssertEqual(center.shown.last??.playing, false, "the system counts on from the last rate it was given")
    }

    func testNowPlayingRunsOnlyOnceTheOutputPlaysAfterAnInterruption() async {
        await player.play(Fixtures.songs(1), source: "")
        output.positionMs = 30_000
        output.pause()
        await player.interrupted(.began)
        output.waits = true
        await player.interrupted(.ended(shouldResume: true))
        XCTAssertTrue(player.playing)
        XCTAssertEqual(center.shown.last??.elapsedMs, 30_000)
        XCTAssertEqual(center.shown.last??.playing, false, "nothing plays while the output waits")
        output.positionMs = 30_040
        output.isPlaying = true
        output.onPlayingChange?()
        XCTAssertEqual(center.shown.last??.elapsedMs, 30_040)
        XCTAssertEqual(center.shown.last??.playing, true)
    }

    func testAnOutputChangeWithNoSongPublishesNothing() async {
        await player.play(Fixtures.songs(1), source: "")
        await player.stop()
        let shown = center.shown.count
        output.onPlayingChange?()
        XCTAssertEqual(center.shown.count, shown)
    }

    func testTheSpeakerLeftForTheReceiverReachesThePlayerNoMore() async throws {
        await player.play(Fixtures.songs(2), source: "")
        let (cast, _) = try await castOutput()
        await player.move(to: cast)
        let reports = transport.paths(.put).count
        output.onInterruption?(.began)
        output.onEnd?()
        output.onFailure?("cannot decode")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(player.playing, "a call on the phone pauses nothing the receiver plays")
        XCTAssertEqual(player.current?.id, 1)
        XCTAssertEqual(transport.paths(.put).count, reports, "no pause is reported for the receiver's session")
        XCTAssertTrue(transport.paths(.post).allSatisfy { $0 == "/playback/sessions" })
    }
}

extension MusicStationTests {
    func testAStationTheSystemPausedWaitsAtTheProgramsEndForPlay() async {
        await player.tune(tuner)
        await tuner.onWake?()
        XCTAssertEqual(asks, 2, "a playing station asks again at the program's end")
        output.pause()
        await player.interrupted(.began)
        await player.interrupted(.ended(shouldResume: false))
        await tuner.onWake?()
        XCTAssertEqual(asks, 2, "another app's audio keeps the speaker")
        XCTAssertFalse(player.playing)
        XCTAssertTrue(output.isPaused)
        await player.toggle()
        XCTAssertEqual(asks, 3, "play tunes in to what is on now")
        XCTAssertTrue(player.playing)
        output.pause()
        await tuner.onWake?()
        XCTAssertEqual(asks, 3, "nor does an output the system paused unannounced")
    }

    func testAStationOffTheAirComesBackAtItsWake() async {
        let (onAir, offAir) = (transport.respond, StationTunerTests.offAir)
        transport.respond = { sent in
            sent.path == "/stations/\(UID.n(6))/playback" ? (.conflict, offAir) : onAir?(sent)
        }
        await player.tune(tuner)
        XCTAssertFalse(player.playing)
        transport.respond = onAir
        await tuner.onWake?()
        XCTAssertEqual(asks, 2)
        XCTAssertTrue(player.playing)
    }
}
