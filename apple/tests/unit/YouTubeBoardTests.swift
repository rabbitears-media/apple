import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class YouTubeBoardTests: XCTestCase {
    var fixture: ReplicaFixture!
    var replica: Replica!
    var youTube: YouTubeModel!
    var board: YouTubeBoard!

    /// Workbench Weekly (60) with 101 videos, one more than a page, the
    /// longer the higher the id; Clockwork Corner (61) with one, watched.
    override func setUp() async throws {
        fixture = ReplicaFixture()
        replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.channel(60, "Workbench Weekly")
            try db.channel(61, "Clockwork Corner")
            for index in 100...200 {
                try db.video(
                    .n(index), "Video \(index)", channel: 60, durationMs: Int64(index) * 1000,
                    added: "2026-01-01T00:00:00Z")
            }
            try db.video(300, "Gears", channel: 61, published: "2026-11-12T00:00:00Z")
            try db.watch(300, for: 1, watched: true)
        }
        let client = ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: RoutingTransport())
        youTube = YouTubeModel(
            client: client, replica: replica, queue: ActionQueue(replica: replica, client: client), profileId: 1)
        board = YouTubeBoard(youTube: youTube)
    }

    override func tearDown() async throws { fixture.remove() }

    func testVideosTakeTheSortAndChannelAndPageOnDemand() async {
        await board.load(.videos, sort: .length, filters: .init(pick: 60))
        XCTAssertEqual(board.videos?.items.count, 100)
        XCTAssertEqual(board.videos?.items.first?.id, 200, "longest first")
        XCTAssertEqual(board.videos?.done, false)
        await board.videos?.loadMore()
        XCTAssertEqual(board.videos?.items.last?.id, 100)
        XCTAssertEqual(board.videos?.done, true)
    }

    func testFiltersCombineAndTheCountSaysHowManyOfAll() async {
        await board.load(.videos, sort: .newest, filters: .init(on: [.unwatched], pick: 61))
        XCTAssertEqual(board.videos?.items.map(\.id), [])
        XCTAssertEqual(board.caption(.videos, filters: .init(on: [.unwatched], pick: 61)), "0 of 102 videos")
        await board.load(.videos, sort: .newest, filters: .init(pick: 61))
        XCTAssertEqual(board.videos?.items.map(\.id), [300])
        await board.load(.videos, sort: .newest, filters: .init())
        XCTAssertEqual(board.caption(.videos, filters: .init()), "102 videos")
    }

    func testASearchAndTheDownloadedFilterNarrowTheVideosAndASearchCountsAsAFilter() async {
        await board.load(.videos, sort: .newest, filters: .init(), query: "Gears")
        XCTAssertEqual(board.videos?.items.map(\.id), [300])
        XCTAssertEqual(board.caption(.videos, filters: .init(), searching: true), "1 of 102 videos")
        await board.load(.videos, sort: .newest, filters: .init(pick: 60), onDevice: [100, 300])
        XCTAssertEqual(board.videos?.items.map(\.id), [100])
    }

    func testChannelsTakeTheirSortAndUnwatchedKeepsThoseWithSomethingNew() async {
        await board.load(.channels, sort: .title, filters: .init())
        XCTAssertEqual(board.channels.map(\.id), [61, 60])
        await board.load(.channels, sort: .title, reversed: true, filters: .init())
        XCTAssertEqual(board.channels.map(\.id), [60, 61])
        await board.load(.channels, sort: .title, filters: .init())
        XCTAssertEqual(board.caption(.channels, filters: .init()), "2 channels")
        XCTAssertEqual(board.caption(.channels, filters: .init(on: [.unwatched])), "1 of 2 channels")
    }

    func testAChannelsVideosComeInTheChosenOrderUnderEachSort() async throws {
        try await replica.seed { db in
            try db.channel(62, "Mixed")
            try db.video(400, "Bravo", channel: 62, published: "2026-03-01T00:00:00Z", durationMs: 2000)
            try db.video(401, "Alpha", channel: 62, published: "2026-01-01T00:00:00Z", durationMs: 1000)
            try db.video(402, "Charlie", channel: 62, published: "2026-02-01T00:00:00Z", durationMs: 3000)
        }
        let expected: [(YouTubeVideoSort, [UID])] = [
            (.newest, [400, 402, 401]), (.oldest, [401, 402, 400]), (.title, [401, 400, 402]),
            (.length, [402, 400, 401]),
        ]
        for (sort, order) in expected {
            let videos = ChannelVideos()
            await videos.load(62, sort: sort, from: youTube)
            XCTAssertEqual(videos.pager?.items.map(\.id), order, "\(sort)")
            XCTAssertEqual(videos.pager?.done, true)
        }
    }

    func testAChannelsVideosPageAHundredAtATime() async throws {
        let videos = ChannelVideos()
        await videos.load(60, sort: .newest, from: youTube)
        let pager = try XCTUnwrap(videos.pager)
        XCTAssertEqual(pager.items.map(\.id), (101...200).reversed().map(UID.n))
        XCTAssertEqual(pager.total, 101, "counted, not read")
        XCTAssertFalse(pager.done)
        await pager.loadMore()
        XCTAssertEqual(pager.items.last?.id, 100)
        XCTAssertTrue(pager.done)
    }

    func testAChannelsVideosStayInPlaceOnAWatchChangeButNewSortOrChannelStartsOver() async throws {
        let videos = ChannelVideos()
        await videos.load(60, sort: .length, from: youTube)
        await videos.pager?.loadMore()
        let pager = try XCTUnwrap(videos.pager)
        XCTAssertEqual(pager.items.count, 101)
        try await replica.seed { try $0.watch(200, for: 1, watched: true) }
        await videos.load(60, sort: .length, from: youTube)
        XCTAssertTrue(videos.pager === pager, "re-read in place")
        XCTAssertEqual(pager.items.count, 101, "every page loaded is read again")
        XCTAssertEqual(pager.items.first?.watched, true)
        await videos.load(60, sort: .oldest, from: youTube)
        XCTAssertFalse(videos.pager === pager)
        XCTAssertEqual(videos.pager?.items.count, 100, "a new sort starts at the first page")
        await videos.load(61, sort: .oldest, from: youTube)
        XCTAssertEqual(videos.pager?.items.map(\.id), [300])
    }

    func testShuffleReadsEveryVideoOfTheChannel() async throws {
        let videos = ChannelVideos()
        await videos.load(60, sort: .newest, from: youTube)
        XCTAssertEqual(videos.pager?.items.count, 100)
        let all = await videos.all()
        XCTAssertEqual(Set(all.map(\.id)), Set((100...200).map(UID.n)))
    }

    func testRefreshRereadsTheLoadedPagesInPlace() async throws {
        await board.load(.videos, sort: .length, filters: .init(pick: 60))
        await board.videos?.loadMore()
        XCTAssertEqual(board.videos?.items.count, 101)
        let shown = board.videos
        try await replica.seed { db in
            try db.watch(200, for: 1, watched: true)
            try db.watch(100, for: 1, watched: true)
        }
        await board.refresh(.videos, sort: .length)
        XCTAssertTrue(board.videos === shown)
        XCTAssertEqual(board.videos?.items.count, 101)
        XCTAssertEqual(board.videos?.items.first?.watched, true)
        XCTAssertEqual(board.videos?.items.last?.watched, true)
    }

    func testChangingTheSortStartsOverFromTheFirstPage() async {
        await board.load(.videos, sort: .length, filters: .init())
        let shown = board.videos
        await board.load(.videos, sort: .title, filters: .init())
        XCTAssertFalse(board.videos === shown)
        XCTAssertEqual(board.videos?.items.first?.title, "Gears")
    }

    func testYouTubeOffersPlaylistsAsTheGridsDoThenStations() {
        XCTAssertEqual(
            YouTubeView.views(playlists: true),
            [.board(.videos), .board(.channels), .playlists, .stations])
        XCTAssertEqual(YouTubeView.views(playlists: false).map(\.title), ["Videos", "Channels", "Stations"])
    }
}
