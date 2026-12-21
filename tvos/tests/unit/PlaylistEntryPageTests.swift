import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// What Select opens on a playlist's row: the page of what the row is, never playing it, but for a song.
final class PlaylistEntryPageTests: XCTestCase {
    private typealias Kind = Components.Schemas.PlaylistEntryKind

    private func entry(_ kind: Kind, item: UID? = .n(7), collection: UID? = nil) -> PlaylistEntry {
        let at = Date(timeIntervalSince1970: 0)
        return PlaylistEntry(
            id: .n(1), playlistId: .n(2), position: 0, itemId: item, collectionId: collection, kind: kind,
            itemCount: 1, durationMs: 0, addedAt: at, createdAt: at, modifiedAt: at)
    }

    func testATitleRowOpensItsDetails() {
        for kind in [Kind.movie, .show, .season, .episode] {
            XCTAssertEqual(PlaylistEntryPage(entry(kind)), .item(.n(7)), "\(kind)")
        }
    }

    func testMusicVideoAndCollectionRowsOpenTheirOwnPages() {
        XCTAssertEqual(PlaylistEntryPage(entry(.album)), .album(.n(7)))
        XCTAssertEqual(PlaylistEntryPage(entry(.artist)), .artist(.n(7)))
        XCTAssertEqual(PlaylistEntryPage(entry(.video)), .video(.n(7)))
        XCTAssertEqual(PlaylistEntryPage(entry(.channel)), .channel(.n(7)))
        XCTAssertEqual(PlaylistEntryPage(entry(.collection, item: nil, collection: .n(9))), .collection(.n(9)))
    }

    func testASongOrAnUnknownRowHasNoPageAndPlays() {
        XCTAssertNil(PlaylistEntryPage(entry(.song)))
        XCTAssertNil(PlaylistEntryPage(entry(.unknown("podcast"))))
        XCTAssertNil(PlaylistEntryPage(entry(.movie, item: nil)), "a row without its id")
    }
}
