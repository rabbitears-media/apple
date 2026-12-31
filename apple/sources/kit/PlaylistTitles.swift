import Foundation
import GRDB
import RabbitEarsAPI

/// Titles by id, as a playlist's entries read them.
extension PlaylistRows {
    /// YouTube videos by id, with the profile's watch state; one the profile may not open is left out.
    static func videos(_ db: Database, _ profile: UID, _ ids: [UID]) throws -> [UID: YouTubeVideo] {
        guard !ids.isEmpty else { return [:] }
        let filter = YouTubeRows.VideoFilter(onDevice: Set(ids), limit: ids.count, audience: .open)
        return Dictionary(try YouTubeRows.videos(db, profile, filter).0.map { ($0.id, $0) }) { first, _ in first }
    }

    /// Songs by id, as the server's music listings read them with nothing left out.
    static func songs(_ db: Database, _ profile: UID, _ ids: [UID]) throws -> [UID: MusicSong] {
        guard !ids.isEmpty else { return [:] }
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT \(MusicRows.songColumns("?"))
                FROM \(MusicRows.songTable) m JOIN item s ON s.id = m.item_id
                WHERE m.item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                """, arguments: [profile, ReplicaRows.json(ids)])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], MusicRows.song($0)) })
    }

    /// Albums by id, counting every song. shortcut: lastPlayedAt stays nil,
    /// as the server reads it from playback sessions the replica lacks.
    static func albums(_ db: Database, _ profile: UID, _ ids: [UID]) throws -> [UID: MusicAlbum] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT al.id, al.library_id, al.parent_id, al.parsed_title, al.parsed_year, al.added_at, ma.artist_name,
                    ma.song_count, ma.duration_ms, ma.lossless,
                    \(ReplicaRows.art("poster_url", "al.id", "?")) AS poster_url
                FROM \(MusicRows.albumTable) ma JOIN item al ON al.id = ma.item_id
                WHERE ma.item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                """, arguments: [profile, ReplicaRows.json(ids)])
        let extras = try MusicRows.extras(db, rows)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], MusicRows.album($0, extras[$0["id"]])) })
    }

    /// Artists by id, counting every album and song.
    static func artists(_ db: Database, _ profile: UID, _ ids: [UID]) throws -> [UID: MusicArtist] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT a.id, a.library_id, a.parsed_title, a.sort_title, a.added_at, mr.album_count, mr.song_count,
                    \(ReplicaRows.art("poster_url", "a.id", "?")) AS poster_url
                FROM \(MusicRows.artistTable) mr JOIN item a ON a.id = mr.item_id
                WHERE mr.item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                """, arguments: [profile, ReplicaRows.json(ids)])
        let extras = try MusicRows.extras(db, rows)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], MusicRows.artist($0, extras[$0["id"]])) })
    }
}
