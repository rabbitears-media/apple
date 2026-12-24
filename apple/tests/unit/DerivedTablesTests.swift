import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// The kit's own definitions of what the server's deprecated replica views derive read, on the server's
/// seeded test fixture, exactly the rows the shipped views do; the views still ship for older apps.
final class DerivedTablesTests: XCTestCase {
    private var db: DatabaseQueue!

    override func setUpWithError() throws {
        db = try DatabaseQueue()
        try db.write { db in
            try db.execute(sql: ReplicaSchema.v1)
            try db.execute(sql: ReplicaSchema.sample)
            try Self.more(db)
        }
    }

    /// Rows the sample lacks that tell the definitions apart: Home row settings, one stored for some kinds,
    /// and an album with an explicit song, a song its artist sings on another's album, and a missing file.
    private static func more(_ db: Database) throws {
        let profiles = try UID.fetchAll(db, sql: "SELECT id FROM account ORDER BY id")
        XCTAssertGreaterThan(profiles.count, 2, "the sample has profiles")
        try db.execute(
            sql: "INSERT INTO home_row VALUES (?, 'occasion', 0, 0), (?, 'new_videos', 1, 1), (?, 'on_now', 1, 0)",
            arguments: [profiles[0], profiles[0], profiles[0]])
        try db.execute(
            sql: """
                INSERT INTO home_row VALUES (?1, 'next_up', 4, 1), (?1, 'on_now', 3, 1), (?1, 'occasion', 2, 1),
                    (?1, 'recently_added', 1, 0), (?1, 'new_videos', 0, 1)
                """, arguments: [profiles[1]])
        try db.item(9001, "artist", "Other Artist", library: 3)
        try db.item(9002, "album", "Other Album", parent: 9001, year: 1999, library: 3)
        let artist = try XCTUnwrap(
            UID.fetchOne(db, sql: "SELECT id FROM item WHERE kind = 'artist' ORDER BY id LIMIT 1"))
        try db.execute(
            sql: """
                INSERT INTO item(id, library_id, parent_id, kind, parsed_title, artist_id, track_number, explicit,
                    added_at)
                VALUES (?, ?, ?, 'song', 'Guest Verse', ?, 2, 1, 0), (?, ?, ?, 'song', 'Clean', NULL, 1, 0, 0)
                """, arguments: [UID.n(9003), UID.n(3), UID.n(9002), artist, UID.n(9004), UID.n(3), UID.n(9002)])
        try db.file(9003, durationMs: 1000, kind: "audio", codec: "flac")
        try db.file(9004, durationMs: 2000, kind: "audio", codec: "mp3", missing: true)
    }

    private func same(_ view: String, _ table: String, columns: String, order: String) throws {
        let (shipped, ours) = try db.read { db in
            (
                try Row.fetchAll(db, sql: "SELECT \(columns) FROM \(view) ORDER BY \(order)"),
                try Row.fetchAll(db, sql: "SELECT \(columns) FROM \(table) ORDER BY \(order)")
            )
        }
        XCTAssertGreaterThan(shipped.count, 0, "\(view) has rows to compare")
        XCTAssertEqual(ours, shipped, view)
    }

    func testItemFiles() throws {
        try same(
            "item_file", ReplicaRows.itemFile, columns: "item_id, edition_id, media_file_id", order: "1, 2, 3")
    }

    func testOccasionMembers() throws {
        try same("occasion_member", OccasionsModel.memberTable, columns: "occasion_id, item_id", order: "1, 2")
    }

    func testMusicArtistsAlbumsAndSongs() throws {
        try same(
            "music_artist", MusicRows.artistTable,
            columns: "item_id, clean, album_count, song_count, clean_album_count, clean_song_count", order: "1")
        try same(
            "music_album", MusicRows.albumTable,
            columns:
                "item_id, artist_name, clean, song_count, duration_ms, clean_song_count, clean_duration_ms, lossless",
            order: "1")
        try same(
            "music_song", MusicRows.songTable,
            columns:
                "item_id, album_title, album_artist_id, performer_id, artist_name, duration_ms, year, codec,"
                + " unavailable, clean",
            order: "1")
    }

    func testPlaylistPlayOrder() throws {
        try same(
            "playlist_row", PlaylistRows.orderTable,
            columns: "playlist_id, seq, entry_id, item_id, edition_id, runtime_ms", order: "1, 2")
    }

    func testWhetherTheServerShowsTMDBsMetadataForEverySetting() throws {
        let sources: [String?] = ["local", "remote", nil]
        let modes: [String?] = ["only", "preferred", nil]
        for source in sources {
            for mode in modes {
                let (shipped, ours) = try db.write { db in
                    try db.execute(
                        sql: "UPDATE server_info SET metadata_source = ?, metadata_mode = ? WHERE id = 1",
                        arguments: [source, mode])
                    return (
                        try Bool.fetchOne(db, sql: "SELECT use_remote FROM metadata_setting"),
                        try Bool.fetchOne(db, sql: "SELECT \(ReplicaRows.usesRemote)")
                    )
                }
                XCTAssertEqual(ours, shipped, "\(source ?? "nil") \(mode ?? "nil")")
            }
        }
        let (shipped, ours) = try db.write { db in
            try db.execute(sql: "DELETE FROM server_info")
            return (
                try Bool.fetchOne(db, sql: "SELECT use_remote FROM metadata_setting"),
                try Bool.fetchOne(db, sql: "SELECT \(ReplicaRows.usesRemote)")
            )
        }
        XCTAssertEqual(ours, shipped, "a server that names no setting")
    }

    func testHomeRowsOfEveryProfile() throws {
        let (shipped, ours) = try db.read { db in
            let profiles = try UID.fetchAll(db, sql: "SELECT id FROM account ORDER BY id")
            let shipped = try Row.fetchAll(
                db, sql: "SELECT account_id, kind, enabled FROM profile_home_row ORDER BY account_id, position, kind"
            ).map { "\($0["account_id"] as UID) \($0["kind"] as String) \($0["enabled"] as Bool)" }
            let read = try HomeRowSetting.read(db, profiles: profiles + [UID.n(9999)])
            XCTAssertNil(read[UID.n(9999)], "a profile the replica lacks has none")
            let ours = profiles.flatMap { id in
                (read[id] ?? []).map { "\(id) \($0.kind.rawValue) \($0.enabled)" }
            }
            return (shipped, ours)
        }
        XCTAssertGreaterThan(shipped.count, 10)
        XCTAssertEqual(ours, shipped)
    }
}
