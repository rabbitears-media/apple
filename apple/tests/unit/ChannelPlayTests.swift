import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A channel's Play, whatever order its page shows the videos in.
@MainActor
final class ChannelPlayTests: XCTestCase {
    var fixture: ReplicaFixture!
    let gate = Latch()

    override func setUp() async throws { fixture = ReplicaFixture() }

    override func tearDown() async throws {
        gate.close()
        fixture.remove()
    }

    /// Avery (1) is part way through Middle (71); Robin (2) has watched nothing. Empty (62) has no videos.
    private func model(_ profile: UID) throws -> YouTubeModel {
        let replica = try fixture.v1 { db in
            try db.preferLocal()
            try db.account(1, "Avery")
            try db.account(2, "Robin")
            try db.library(4, "youtube")
            try db.channel(60, "Workbench Weekly")
            try db.channel(62, "Empty")
            try db.channel(61, "Rewatched")
            try db.video(70, "Oldest", channel: 60, published: "2026-11-10T00:00:00Z")
            try db.video(71, "Middle", channel: 60, published: "2026-11-12T00:00:00Z")
            try db.video(72, "Newest", channel: 60, published: "2026-11-16T00:00:00Z")
            try db.watch(71, for: 1, position: 60_000, played: "2026-11-20T00:00:00Z")
            try db.video(73, "Seen", channel: 61, published: "2026-11-01T00:00:00Z")
            try db.watch(73, for: 1, position: 30_000, watched: true, played: "2026-11-21T00:00:00Z")
        }
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: RoutingTransport())
        let gate = gate
        return YouTubeModel(
            client: client, replica: replica,
            queue: ActionQueue(replica: replica, client: client, debounce: { await gate.wait() }), profileId: profile)
    }

    /// What a channel tile's menu reads of `youTube`'s profile, without reading the channel: whether its Play
    /// resumes, and what it plays.
    private func tile(_ youTube: YouTubeModel, _ channel: UID) async throws -> (resumes: Bool, play: UID?) {
        let catalog = CatalogModel(client: youTube.client, replica: youTube.replica, profileId: youTube.profileId)
        await catalog.load()
        return (catalog.catalog.resumes(channel: channel), try await youTube.play(channel: channel)?.id)
    }

    func testPlayResumesTheVideoInProgress() async throws {
        let youTube = try model(1)
        for sort in [YouTubeVideoSort.newest, .oldest, .title] {
            let videos = ChannelVideos()
            await videos.load(60, sort: sort, from: youTube)
            XCTAssertEqual(videos.pager?.items.count, 3, "\(sort)")
            let detail = try await youTube.channel(60)
            XCTAssertEqual(detail.play?.id, 71, "\(sort)")
            XCTAssertTrue(detail.resumes, "\(sort)")
        }
        let menu = try await tile(youTube, 60)
        XCTAssertTrue(menu.resumes)
        XCTAssertEqual(menu.play, 71)
    }

    /// A watched video that keeps a position resumes on the page and on the tile alike.
    func testAWatchedVideoWithAPositionResumesOnThePageAndTheTile() async throws {
        let youTube = try model(1)
        let detail = try await youTube.channel(61)
        let menu = try await tile(youTube, 61)
        XCTAssertEqual(detail.play?.id, 73)
        XCTAssertTrue(detail.resumes)
        XCTAssertTrue(menu.resumes)
        XCTAssertEqual(menu.play, 73)
    }

    func testPlayIsTheNewestVideoWithNoneInProgress() async throws {
        let youTube = try model(2)
        for sort in [YouTubeVideoSort.newest, .oldest, .title] {
            let videos = ChannelVideos()
            await videos.load(60, sort: sort, from: youTube)
            XCTAssertEqual(videos.pager?.items.count, 3, "\(sort)")
            let detail = try await youTube.channel(60)
            XCTAssertEqual(detail.play?.id, 72, "\(sort)")
            XCTAssertFalse(detail.resumes, "\(sort)")
        }
        let menu = try await tile(youTube, 60)
        XCTAssertFalse(menu.resumes)
        XCTAssertEqual(menu.play, 72)
        let empty = try await youTube.channel(62)
        XCTAssertNil(empty.play)
        XCTAssertFalse(empty.resumes)
        let none = try await tile(youTube, 62)
        XCTAssertFalse(none.resumes)
        XCTAssertNil(none.play)
        let missing = try await tile(youTube, 99)
        XCTAssertFalse(missing.resumes)
        XCTAssertNil(missing.play)
    }
}
