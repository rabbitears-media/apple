import Foundation

/// The replica's music tables the server ships as the music_artist, music_album and music_song views.
extension MusicRows {
    /// Whether a kid hears song `song`: it is not explicit.
    private static func cleanSong(_ song: String) -> String { "\(song).explicit = 0" }

    /// Whether a kid hears album `album`: a song of it is clean.
    private static func cleanAlbum(_ album: String) -> String {
        "EXISTS (SELECT 1 FROM item cs WHERE cs.parent_id = \(album).id AND cs.explicit = 0)"
    }

    /// Each artist by `item_id`, with whether a kid hears it, its albums and songs, and those a kid hears; a
    /// song of the artist on another artist's album counts. A table to read FROM under an alias.
    static let artistTable = """
        (SELECT a.id AS item_id,
            EXISTS (SELECT 1 FROM item cs WHERE cs.explicit = 0 AND +cs.kind = 'song'
                AND (cs.artist_id = a.id OR cs.parent_id IN (SELECT ca.id FROM item ca WHERE ca.parent_id = a.id)))
                AS clean,
            \(albums("a", clean: false)) AS album_count, \(songs("a", clean: false)) AS song_count,
            \(albums("a", clean: true)) AS clean_album_count, \(songs("a", clean: true)) AS clean_song_count
        FROM item a WHERE a.kind = 'artist')
        """

    private static func albums(_ artist: String, clean: Bool) -> String {
        let kept = clean ? " AND \(cleanAlbum("al"))" : ""
        return "(SELECT COUNT(*) FROM item al WHERE al.parent_id = \(artist).id AND al.kind = 'album'\(kept))"
    }

    private static func songs(_ artist: String, clean: Bool) -> String {
        let kept = clean ? " AND \(cleanSong("s"))" : ""
        return """
            ((SELECT COUNT(*) FROM item al JOIN item s ON s.parent_id = al.id
                WHERE al.parent_id = \(artist).id AND +s.kind = 'song'\(kept))
            + (SELECT COUNT(*) FROM item s JOIN item al ON al.id = s.parent_id
                WHERE s.artist_id = \(artist).id AND +s.kind = 'song' AND al.parent_id IS NOT \(artist).id\(kept)))
            """
    }

    /// Each album by `item_id`, with its artist's name, whether a kid hears it, its songs and their length,
    /// those a kid hears, and whether every song has a lossless audio track. A table to read FROM under an
    /// alias.
    static let albumTable = """
        (SELECT al.id AS item_id, ar.parsed_title AS artist_name, \(cleanAlbum("al")) AS clean,
            (SELECT COUNT(*) FROM item s WHERE s.parent_id = al.id) AS song_count,
            \(albumLength("al", clean: false)) AS duration_ms,
            (SELECT COUNT(*) FROM item s WHERE s.parent_id = al.id AND \(cleanSong("s"))) AS clean_song_count,
            \(albumLength("al", clean: true)) AS clean_duration_ms,
            (EXISTS (SELECT 1 FROM item s WHERE s.parent_id = al.id) AND NOT EXISTS (SELECT 1 FROM item s
                WHERE s.parent_id = al.id AND NOT EXISTS (SELECT 1 FROM \(ReplicaRows.itemFile) x
                    JOIN track t ON t.media_file_id = x.media_file_id
                    WHERE x.item_id = s.id AND t.kind = 'audio'
                        AND (t.codec IN ('flac', 'alac', 'wavpack') OR substr(t.codec, 1, 4) = 'pcm_'))))
                AS lossless
        FROM item al JOIN item ar ON ar.id = al.parent_id WHERE al.kind = 'album')
        """

    private static func albumLength(_ album: String, clean: Bool) -> String {
        let kept = clean ? " AND \(cleanSong("s"))" : ""
        return """
            (SELECT COALESCE(SUM(f.duration_ms), 0) FROM item s JOIN \(ReplicaRows.itemFile) x ON x.item_id = s.id
                JOIN media_file f ON f.id = x.media_file_id WHERE s.parent_id = \(album).id\(kept))
            """
    }

    /// Each song by `item_id`, with its album's title and artist, its performer and their name, its first
    /// file's length, its year or its album's, its first audio codec, whether every file is missing, and
    /// whether a kid hears it. A table to read FROM under an alias.
    static let songTable = """
        (SELECT s.id AS item_id, al.parsed_title AS album_title, al.parent_id AS album_artist_id,
            COALESCE(s.artist_id, al.parent_id) AS performer_id,
            COALESCE(pa.parsed_title, ar.parsed_title) AS artist_name,
            (SELECT f.duration_ms FROM \(ReplicaRows.itemFile) x JOIN media_file f ON f.id = x.media_file_id
                WHERE x.item_id = s.id ORDER BY f.id LIMIT 1) AS duration_ms,
            COALESCE(s.parsed_year, al.parsed_year) AS year,
            (SELECT t.codec FROM \(ReplicaRows.itemFile) x JOIN track t ON t.media_file_id = x.media_file_id
                WHERE x.item_id = s.id AND t.kind = 'audio' ORDER BY x.media_file_id, t.stream_index LIMIT 1) AS codec,
            \(ReplicaRows.unavailable("s.id")) AS unavailable, \(cleanSong("s")) AS clean
        FROM item s JOIN item al ON al.id = s.parent_id JOIN item ar ON ar.id = al.parent_id
            LEFT JOIN item pa ON pa.id = s.artist_id
        WHERE s.kind = 'song')
        """
}
