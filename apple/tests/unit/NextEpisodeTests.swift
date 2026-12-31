import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class NextEpisodeTests: XCTestCase {
    let second = Fixtures.decode(Fixtures.item(22, "episode", "Second"), as: Item.self)

    func testTheNextEpisodePlaysFromTheStartInTheOpenCover() {
        let shelf = FakeVideoBrowser()
        let pilot = PlayRequest(
            item: Fixtures.decode(Fixtures.item(21, "episode", "Pilot"), as: Item.self), positionMs: 600_000)
        shelf.playing = pilot
        shelf.playNext(second)
        XCTAssertEqual(shelf.playing?.id, pilot.id)
        XCTAssertEqual(shelf.playing?.item.id, 22)
        XCTAssertEqual(shelf.playing?.positionMs, 0)
    }

    func testWithNothingOpenItOpensAPlayer() {
        let shelf = FakeVideoBrowser()
        shelf.playNext(second)
        XCTAssertEqual(shelf.playing?.item.id, 22)
    }

    func testAVideoPlaysAsItsItemUnlessTheOpenPlayerWatchesItTogetherAlready() {
        let shelf = FakeVideoBrowser()
        let video = Fixtures.decode(Fixtures.video(70, "Lathe"), as: YouTubeVideo.self)
        shelf.play(video, from: 41_000, alone: true)
        XCTAssertEqual(shelf.playing?.item, Item(video: video))
        XCTAssertEqual(shelf.playing?.positionMs, 41_000)
        XCTAssertEqual(shelf.playing?.alone, true)
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: RoutingTransport())
        let together = WatchTogetherModel(client: client, profileId: 1, itemId: 70)
        shelf.play(video, together: together)
        let watching = shelf.playing
        XCTAssertTrue(watching?.together === together)
        shelf.play(video, from: 0, together: WatchTogetherModel(client: client, profileId: 1, itemId: 70))
        XCTAssertEqual(shelf.playing?.id, watching?.id, "the player up already watches it together")
        shelf.play(video)
        XCTAssertNil(shelf.playing?.together, "alone, it plays over the shared one")
    }
}
