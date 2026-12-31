import AVFoundation
import XCTest

@testable import RabbitEarsKit

final class ControlsFadeTests: XCTestCase {
    func testFadeStartsSoonerAndEndsWhenTheControlsUsedToVanish() {
        XCTAssertEqual(ControlsFade.delay, 2)
        XCTAssertEqual(ControlsFade.remoteDelay, 3)
        XCTAssertEqual(ControlsFade.fade, 1)
        XCTAssertEqual(ControlsFade.delay + ControlsFade.fade, 3)
        XCTAssertEqual(ControlsFade.remoteDelay + ControlsFade.fade, 4)
    }
}

/// The wait before the fade, on a real AVPlayer: playback that starts or
/// resumes with no touch on the player, as autoplay, a station, a slow
/// start or a remote command does, still lets the controls go.
@MainActor
final class ControlsIdleTests: XCTestCase {
    func testPlaybackThatStartsAfterTheDelayStillLetsTheControlsGo() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        let idle = Task { await ControlsFade.idle(player, for: 0.3) }
        try await Task.sleep(for: .milliseconds(600))
        player.play()
        let started = ContinuousClock.now
        let gone = await idle.value
        XCTAssertTrue(gone)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - started, .milliseconds(300), "a full delay of playing")
        player.pause()
    }

    func testAPauseHoldsTheControlsUntilPlaybackResumes() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        player.play()
        var done = false
        let idle = Task {
            let gone = await ControlsFade.idle(player, for: 0.3)
            done = true
            return gone
        }
        try await Task.sleep(for: .milliseconds(100))
        player.pause()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(done, "paused at the end of the delay")
        player.play()
        let gone = await idle.value
        XCTAssertTrue(gone)
        player.pause()
    }

    func testCancellingTheWaitKeepsTheControls() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        let idle = Task { await ControlsFade.idle(player, for: 0.3) }
        try await Task.sleep(for: .milliseconds(500))
        idle.cancel()
        let gone = await idle.value
        XCTAssertFalse(gone)
    }
}

/// When a player's controls leave and come back: the rule every player view runs its own idle wait through.
@MainActor
final class ControlsVisibilityTests: XCTestCase {
    func testIdlePlaybackTakesTheControlsAwayAndActivityBringsThemBack() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        player.play()
        let controls = ControlsVisibility()
        let gone = await controls.fade(player, after: 0.1, reduceMotion: true) { false }
        XCTAssertTrue(gone)
        XCTAssertEqual([controls.shown, controls.gone], [false, true])
        let waited = controls.activity
        controls.poke()
        XCTAssertEqual([controls.shown, controls.gone], [true, false])
        XCTAssertNotEqual(controls.activity, waited, "a new idle wait")
        player.pause()
    }

    func testWhatHoldsTheControlsAtTheEndOfTheWaitKeepsThem() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        player.play()
        let controls = ControlsVisibility()
        var asked = false
        let gone = await controls.fade(player, after: 0.1, reduceMotion: false) {
            asked = true
            return true
        }
        XCTAssertTrue(asked)
        XCTAssertFalse(gone)
        XCTAssertEqual([controls.shown, controls.gone], [true, false])
        player.pause()
    }

    func testActivityDuringTheFadeKeepsTheControls() async throws {
        let player = AVPlayer(url: try AVAudioOutputTests.audioFile(seconds: 5))
        player.play()
        let controls = ControlsVisibility()
        let fading = Task { await controls.fade(player, after: 0.1, reduceMotion: false) { false } }
        try await until("the fade starts") { !controls.shown }
        fading.cancel()
        controls.poke()
        let gone = await fading.value
        XCTAssertFalse(gone)
        XCTAssertEqual([controls.shown, controls.gone], [true, false])
        player.pause()
    }

    func testActivitySoonAfterTheWaitRestartedShowsTheControlsAndLeavesTheWaitRunning() {
        let coalesced = ControlsVisibility(coalescing: .seconds(60))
        coalesced.hide()
        coalesced.poke()
        XCTAssertEqual([coalesced.shown, coalesced.gone], [true, false])
        XCTAssertEqual(coalesced.activity, 0)
        let every = ControlsVisibility()
        every.poke()
        every.poke()
        XCTAssertEqual(every.activity, 2)
    }

    func testHidingTakesThemAwayAtOnce() {
        let controls = ControlsVisibility()
        controls.hide()
        XCTAssertEqual([controls.shown, controls.gone], [false, true])
    }
}
