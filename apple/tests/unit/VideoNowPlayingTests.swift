import Foundation
import MediaPlayer
import XCTest

@testable import RabbitEarsKit

@MainActor
final class VideoNowPlayingTests: XCTestCase {
    private let skips = VideoTransport(back: ._10, forward: ._30)

    func testAVideoShowsItsTitlesPositionAndRate() {
        let output = FakeOutput()
        output.positionMs = 61_500
        let info = skips.nowPlaying(
            title: "Sprite Fright", subtitle: "2021", itemId: 7, durationMs: 629_000, output: output)
        let values = SystemNowPlayingCenter.values(info)
        XCTAssertEqual(values[MPMediaItemPropertyTitle] as? String, "Sprite Fright")
        XCTAssertEqual(values[MPMediaItemPropertyArtist] as? String, "2021")
        XCTAssertEqual(values[MPMediaItemPropertyPlaybackDuration] as? Double, 629)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 61.5)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1)
        XCTAssertEqual(values[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.video.rawValue)
        XCTAssertEqual(info.artworkItemId, 7)
    }

    func testARequestShowsItsShowAndEpisodeAndTheOutputsLength() {
        let catalog = Catalog(
            items: [
                Fixtures.item(10, "show", "Severance"),
                Fixtures.item(11, "season", "Season 1", parent: 10, season: 1),
                Fixtures.item(101, "episode", "Good News", parent: 11, season: 1, episode: 1),
            ].map { Fixtures.decode($0, as: Item.self) }, watch: [])
        let output = FakeOutput()
        output.durationMs = 3_000_000
        let info = skips.nowPlaying(PlayRequest(item: catalog.item(101)!), in: catalog, output: output)
        XCTAssertEqual([info.title, info.artist], ["Severance", "S1 E1 · Good News"])
        XCTAssertEqual(info.artworkItemId, 101)
        XCTAssertEqual(info.durationMs, 3_000_000)
        XCTAssertEqual(info.video, skips)
    }

    func testAPausedOrBufferingVideoShowsNoRate() {
        let output = FakeOutput()
        output.isPaused = true
        XCTAssertFalse(video(output).playing)
        output.isPaused = false
        output.isBuffering = true
        XCTAssertFalse(video(output).playing, "the lock screen’s clock would run ahead of the picture")
    }

    func testAVideoOffersSkipAndScrubInsteadOfAQueue() {
        let center = SystemNowPlayingCenter { _ in nil }
        let commands = MPRemoteCommandCenter.shared()
        center.show(video(FakeOutput()))
        XCTAssertTrue(commands.skipBackwardCommand.isEnabled)
        XCTAssertTrue(commands.skipForwardCommand.isEnabled)
        XCTAssertEqual(commands.skipBackwardCommand.preferredIntervals, [10])
        XCTAssertEqual(commands.skipForwardCommand.preferredIntervals, [30])
        XCTAssertTrue(commands.changePlaybackPositionCommand.isEnabled)
        XCTAssertTrue(commands.togglePlayPauseCommand.isEnabled)
        XCTAssertFalse(commands.nextTrackCommand.isEnabled)
        XCTAssertFalse(commands.changeShuffleModeCommand.isEnabled)
        XCTAssertFalse(commands.stopCommand.isEnabled)

        center.show(
            NowPlayingInfo(
                title: "Song 1", artist: "Radiohead", album: "In Rainbows", artworkItemId: 9, durationMs: 240_000,
                elapsedMs: 0, playing: true, shuffled: false, repeatMode: .off, stopOnly: false))
        XCTAssertFalse(commands.skipBackwardCommand.isEnabled, "music keeps next and previous")
        XCTAssertFalse(commands.skipForwardCommand.isEnabled)
        XCTAssertTrue(commands.nextTrackCommand.isEnabled)
        center.show(nil)
    }

    func testTheVideoTakesTheCommandsAndPublishesUntilItsTaskEnds() async throws {
        let center = FakeNowPlaying()
        let output = FakeOutput()
        output.isPaused = true
        var toggles = 0
        var skipped: [Double] = []
        let showing = Task {
            await center.showVideo(
                { self.video(output) }, output: output, toggle: { toggles += 1 }, seek: { _ in },
                skip: { skipped.append($0) })
        }
        try await until { center.shown.count >= 1 }
        center.onCommand?(.skip(seconds: -10))
        center.onCommand?(.pause)
        center.onCommand?(.play)
        XCTAssertEqual(skipped, [-10])
        XCTAssertEqual(toggles, 1, "a paused player only plays")
        output.positionMs = 5_000
        try await until { center.shown.last??.elapsedMs == 5_000 }
        showing.cancel()
        await showing.value
        let count = center.shown.count
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(center.shown.count, count, "a closed player leaves the center to the music")
    }

    func testAPausedVideoIsSentOnceAndAgainOnlyWhenItMoves() async throws {
        let center = FakeNowPlaying()
        let output = FakeOutput()
        output.isPaused = true
        output.positionMs = 5_000
        let showing = Task {
            await center.showVideo({ self.video(output) }, output: output, toggle: {}, seek: { _ in }, skip: { _ in })
        }
        try await until { center.shown.count == 1 }
        try await Task.sleep(for: .milliseconds(1_300))
        XCTAssertEqual(center.shown.count, 1, "sent again with nothing changed")
        output.positionMs = 9_000
        try await until { center.shown.last??.elapsedMs == 9_000 }
        showing.cancel()
        await showing.value
    }

    /// The system runs the elapsed time on at the rate sent, so only a change, or a time off that, is sent again.
    func testWhatTheSystemShowsAlreadyIsNotSentAgain() {
        let sent = info(elapsedMs: 60_000, playing: true)
        func shows(_ next: NowPlayingInfo?, sent: NowPlayingInfo?, after seconds: Double = 2) -> Bool {
            NowPlayingInfo.shows(next, sent: sent, after: .seconds(seconds))
        }
        XCTAssertTrue(shows(info(elapsedMs: 62_400, playing: true), sent: sent))
        XCTAssertFalse(shows(info(elapsedMs: 63_500, playing: true), sent: sent), "a seek ahead")
        XCTAssertFalse(shows(info(elapsedMs: 60_500, playing: true), sent: sent), "a seek back")
        XCTAssertFalse(shows(info(elapsedMs: 62_000, playing: false), sent: sent), "a pause")
        XCTAssertFalse(shows(info(elapsedMs: 62_000, playing: true, title: "Cosmos Laundromat"), sent: sent))
        let paused = info(elapsedMs: 60_000, playing: false)
        XCTAssertTrue(shows(paused, sent: paused, after: 30))
        XCTAssertFalse(shows(info(elapsedMs: 60_500, playing: false), sent: paused), "a seek while paused")
        XCTAssertTrue(shows(nil, sent: nil))
        XCTAssertFalse(shows(nil, sent: sent))
        XCTAssertFalse(shows(sent, sent: nil))
    }

    func testTheMusicLettingGoLeavesTheCenterToAVideoThatTookItFirst() async throws {
        let center = FakeNowPlaying()
        let music = NSObject()
        center.take(music) { _ in XCTFail("the music heard the video's command") }
        let output = FakeOutput()
        output.isPaused = true
        var toggles = 0
        let showing = Task {
            await center.showVideo(
                { self.video(output) }, output: output, toggle: { toggles += 1 }, seek: { _ in }, skip: { _ in })
        }
        try await until { center.shown.count >= 1 }
        center.release(music)
        XCTAssertEqual(center.shown.last??.title, "Sprite Fright", "the music blanked the video's Now Playing")
        center.onCommand?(.toggle)
        XCTAssertEqual(toggles, 1, "the music took the video's Play/Pause away")
        showing.cancel()
        await showing.value

        center.take(music) { _ in }
        center.release(music)
        XCTAssertNil(center.onCommand, "the music kept the commands it let go")
        XCTAssertNil(center.shown.last ?? nil)
    }

    func testPlayAndPauseActOnlyWhenTheyChangeSomething() {
        var toggles = 0
        var seeks: [Int64] = []
        var skipped: [Double] = []
        func perform(_ command: RemoteCommand, paused: Bool) {
            VideoTransport.perform(
                command, paused: paused, toggle: { toggles += 1 }, seek: { seeks.append($0) },
                skip: { skipped.append($0) })
        }
        perform(.play, paused: false)
        perform(.pause, paused: true)
        XCTAssertEqual(toggles, 0)
        perform(.play, paused: true)
        perform(.pause, paused: false)
        perform(.toggle, paused: false)
        XCTAssertEqual(toggles, 3)
        perform(.seek(ms: 42_000), paused: false)
        perform(.skip(seconds: 30), paused: true)
        perform(.next, paused: false)
        XCTAssertEqual(seeks, [42_000])
        XCTAssertEqual(skipped, [30])
        XCTAssertEqual(toggles, 3)
    }

    func testThePlayerNamesTheReceiverItPlaysOn() {
        XCTAssertEqual(AirPlayNotice.text("Living Room"), "Playing on Living Room")
        XCTAssertEqual(AirPlayNotice.text(nil), "Playing on AirPlay")
    }

    #if os(iOS)
        func testAirPlaySendsTheVideoRatherThanAMirroredScreen() {
            let player = AVPlayerOutput().player
            XCTAssertTrue(player.allowsExternalPlayback)
            XCTAssertTrue(player.usesExternalPlaybackWhileExternalScreenIsActive)
        }
    #endif

    private func info(elapsedMs: Int64, playing: Bool, title: String = "Sprite Fright") -> NowPlayingInfo {
        NowPlayingInfo(
            title: title, artist: "", album: "", artworkItemId: 7, durationMs: 629_000, elapsedMs: elapsedMs,
            playing: playing, shuffled: false, repeatMode: .off, stopOnly: false, video: skips)
    }

    private func video(_ output: FakeOutput) -> NowPlayingInfo {
        skips.nowPlaying(title: "Sprite Fright", subtitle: nil, itemId: 7, durationMs: 629_000, output: output)
    }
}
