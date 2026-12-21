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

    func testAnInterruptionReportsThePauseOnceAndTheTicksStayQuiet() async {
        await player.play(Fixtures.songs(1), source: "")
        output.pause()
        await player.interrupted(.began)
        await player.tick()
        await player.interrupted(.began)
        XCTAssertEqual(positionReports(), [true])
    }

    /// A video opening pauses the music while the next song's session is being opened; that song stays paused.
    func testAPauseWhileTheNextSongStartsKeepsItPaused() async {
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
        await player.pause()
        release.signal()
        await next.value
        XCTAssertEqual(player.current?.id, 2)
        XCTAssertFalse(player.playing)
        XCTAssertTrue(output.isPaused, "the song that opened plays over the video")
    }
}
