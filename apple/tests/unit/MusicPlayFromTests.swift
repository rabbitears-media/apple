import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// An artist's or album's Play, which reads its songs from the music model.
extension MusicPlayerTests {
    func testAnArtistPlaysTheirSongsUnderTheirNameAndAnAlbumItsOwnUnderItsTitle() async throws {
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        let replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.library(3, "music")
            try db.artist(40, "Radiohead")
            try db.album(50, "In Rainbows", artist: 40, year: 2007)
            try db.album(51, "OK Computer", artist: 40, year: 1997)
            try db.song(1, "15 Step", album: 50, track: 1)
            try db.song(4, "Airbag", album: 51, track: 1)
        }
        let music = MusicModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            replica: replica, profileId: 1)
        let added = Date(timeIntervalSince1970: 0)
        let radiohead = MusicArtist(
            id: 40, libraryId: 3, name: "Radiohead", sortName: "Radiohead", albumCount: 2, songCount: 2, genres: [],
            addedAt: added)
        let inRainbows = MusicAlbum(
            id: 50, libraryId: 3, artistId: 40, artistName: "Radiohead", title: "In Rainbows", songCount: 1,
            durationMs: 200_000, lossless: true, genres: [], addedAt: added)

        await player.play(radiohead, in: music)
        XCTAssertEqual(player.queue.source, "Radiohead")
        XCTAssertEqual(player.queue.entries.map(\.song.id), [4, 1], "oldest album first")

        await player.play(inRainbows, in: music)
        XCTAssertEqual(player.queue.source, "In Rainbows")
        XCTAssertEqual(player.queue.entries.map(\.song.id), [1])

        await player.play(radiohead, in: nil)
        XCTAssertEqual(player.queue.source, "In Rainbows", "no music to read plays nothing")
    }
}
