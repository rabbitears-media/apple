import Foundation
import GRDB
import RabbitEarsAPI

/// Playlists, their entries and play order as the server answers them to
/// the active profile for the same rows. Totals count only the play
/// order's rows the profile may see, as playlist.Repo's visible clause does.
enum PlaylistRows {
    /// Whether the item in `column` is one the profile bound at :profile may see.
    static func seen(_ column: String) -> String {
        ReplicaRows.browsed(column, profile: ":profile")
    }

    /// Every playlist's play order to everyone, before any profile's visibility, as columns `playlist_id`,
    /// `seq` (from 0 in each playlist), `entry_id`, `item_id`, `edition_id` and `runtime_ms`: a movie,
    /// episode, song or video plays itself in its entry's edition, else its default; a channel its videos
    /// oldest first; a show or season its episodes; an album its songs; an artist its albums' songs, newest
    /// album first, then the songs it performs on others'; a collection its movies by release. A row whose
    /// edition has no file is left out. A table to read FROM under an alias.
    static let orderTable = order(of: "TRUE")

    /// `orderTable` for the one playlist bound at :playlist, whose entries alone it reads.
    static let playlistOrderTable = order(of: "e.playlist_id = :playlist")

    /// `entries` filters each branch's `playlist_entry e` before it expands, so the index on playlist_id serves it.
    private static func order(of entries: String) -> String {
        """
        (WITH x AS (
            SELECT e.id AS entry_id, e.rank AS pos, i.id AS item_id,
                COALESCE(e.edition_id, \(ActionQueue.defaultEdition("i.id"))) AS edition_id,
                0 AS k1, 0 AS k2, '' AS k3, 0 AS k4, 0 AS k5, 0 AS k6, 0 AS k7, '' AS k8
            FROM playlist_entry e CROSS JOIN item i ON i.id = e.item_id
            WHERE \(entries) AND i.kind IN ('movie', 'episode', 'song', 'video')
            UNION ALL
            SELECT e.id, e.rank, v.id, \(ActionQueue.defaultEdition("v.id")), yv.published_at IS NULL,
                COALESCE(yv.published_at, 0), '', v.added_at, 0, 0, 0, ''
            FROM playlist_entry e CROSS JOIN item v ON v.parent_id = e.item_id AND v.kind = 'video'
                LEFT JOIN item_metadata yv ON yv.item_id = v.id
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, ep.id, \(ActionQueue.defaultEdition("ep.id")), COALESCE(se.season_number, 0) = 0,
                se.season_number, '', se.id, 0, 0, ep.episode_number, ''
            FROM playlist_entry e CROSS JOIN item se ON se.parent_id = e.item_id AND se.kind = 'season'
                CROSS JOIN item ep ON ep.parent_id = se.id AND ep.kind = 'episode'
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, ep.id, \(ActionQueue.defaultEdition("ep.id")), 0, 0, '', 0, 0, 0,
                ep.episode_number, ''
            FROM playlist_entry e CROSS JOIN item ep ON ep.parent_id = e.item_id AND ep.kind = 'episode'
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, s.id, \(ActionQueue.defaultEdition("s.id")), 0, 0, '', 0, COALESCE(s.disc_number, 1),
                s.track_number IS NULL, s.track_number, COALESCE(s.sort_title, s.parsed_title)
            FROM playlist_entry e CROSS JOIN item s ON s.parent_id = e.item_id AND s.kind = 'song'
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, s.id, \(ActionQueue.defaultEdition("s.id")), al.parsed_year IS NULL, -al.parsed_year,
                COALESCE(al.sort_title, al.parsed_title), al.id, COALESCE(s.disc_number, 1), s.track_number IS NULL,
                s.track_number, COALESCE(s.sort_title, s.parsed_title)
            FROM playlist_entry e CROSS JOIN item al ON al.parent_id = e.item_id AND al.kind = 'album'
                CROSS JOIN item s ON s.parent_id = al.id AND s.kind = 'song'
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, s.id, \(ActionQueue.defaultEdition("s.id")), al.parsed_year IS NULL, -al.parsed_year,
                COALESCE(al.sort_title, al.parsed_title), al.id, COALESCE(s.disc_number, 1), s.track_number IS NULL,
                s.track_number, COALESCE(s.sort_title, s.parsed_title)
            FROM playlist_entry e CROSS JOIN item s ON s.artist_id = e.item_id AND +s.kind = 'song'
                CROSS JOIN item al ON al.id = s.parent_id AND al.parent_id != e.item_id
            WHERE \(entries)
            UNION ALL
            SELECT e.id, e.rank, item.id, \(ActionQueue.defaultEdition("item.id")), 0, 0,
                COALESCE((SELECT md.release_date FROM shown_metadata md WHERE md.item_id = item.id),
                    CAST(item.parsed_year AS TEXT), '~'), 0, 0, 0, 0, item.sort_title
            FROM playlist_entry e CROSS JOIN collection_movie cm ON cm.collection_id = e.collection_id
                CROSS JOIN item ON item.id = cm.item_id
            WHERE \(entries))
        SELECT pe.playlist_id,
            ROW_NUMBER() OVER (PARTITION BY pe.playlist_id ORDER BY x.pos, x.entry_id, x.k1, x.k2,
                x.k3 COLLATE NOCASE, x.k4, x.k5, x.k6, x.k7, x.k8 COLLATE NOCASE, x.item_id) - 1 AS seq,
            x.entry_id, x.item_id, x.edition_id,
            \(ReplicaRows.runtime(ofEdition: "x.edition_id")) AS runtime_ms
        FROM x CROSS JOIN playlist_entry pe ON pe.id = x.entry_id
        WHERE x.edition_id IS NULL OR EXISTS (SELECT 1 FROM edition_file vf WHERE vf.edition_id = x.edition_id))
        """
    }

    /// The playlists profile_playlist lists for the profile, by name, as listPlaylists answers; with `kind`,
    /// those of that kind.
    static func playlists(_ db: Database, profile: UID, kind: PlaylistKind? = nil) throws -> [Playlist] {
        guard kind != nil else {
            return try playlists(db, profile: profile, order: orderTable, where: "p.id IN \(listed)")
        }
        return try playlists(
            db, profile: profile, kind: kind,
            order: order(of: "e.playlist_id IN (SELECT k.id FROM playlist k WHERE k.kind = :kind)"),
            where: "p.id IN \(listed) AND p.kind = :kind")
    }

    /// One playlist the profile owns or that profile_playlist lists, as getPlaylist answers; nil when neither.
    static func playlist(_ db: Database, profile: UID, id: UID) throws -> Playlist? {
        try playlists(db, profile: profile, id: id, order: playlistOrderTable, where: reached).first
    }

    /// Whether `playlist(id:)` finds the playlist, without reading it.
    static func reaches(_ db: Database, profile: UID, id: UID) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM playlist p WHERE \(reached))",
            arguments: ["playlist": id, "profile": profile]) ?? false
    }

    private static let listed = "(SELECT playlist_id FROM profile_playlist WHERE account_id = :profile)"
    private static let reached = "p.id = :playlist AND (p.owner_id = :profile OR p.id IN \(listed))"

    /// `t` holds each playlist's rows the profile may see, read in one pass over `order`, which need hold no
    /// playlist but those `condition` keeps: each further copy of that order in the read, or of profile_playlist,
    /// which reads it too, adds the cursors that SQLite counts toward its subquery nesting limit.
    private static func playlists(
        _ db: Database, profile: UID, id: UID? = nil, kind: PlaylistKind? = nil, order: String,
        where condition: String
    ) throws -> [Playlist] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT q.*, \(ReplicaRows.art("poster_url", "q.art_item_id", ":profile")) AS poster_url FROM (
                SELECT p.id, COALESCE(p.owner_id, \(ReplicaPeople.nilId)) AS owner, p.name, p.kind, p.last_played_at,
                    p.created_at, p.modified_at, p.created_by, p.modified_by,
                    CASE WHEN p.owner_id = :profile THEN 'owner'
                        WHEN (SELECT MAX(ra.access = 'write') FROM playlist_reach ra
                            WHERE ra.playlist_id = p.id AND ra.account_id = :profile)
                            AND (SELECT kind FROM account WHERE id = :profile) <> 'kid' THEN 'write'
                        ELSE 'read' END AS access,
                    EXISTS (SELECT 1 FROM playlist_share s WHERE s.playlist_id = p.id)
                        OR EXISTS (SELECT 1 FROM playlist_household_share s WHERE s.playlist_id = p.id) AS any_share,
                    COALESCE(t.n, 0) AS item_count, COALESCE(t.ms, 0) AS duration_ms,
                    COALESCE(t.unwatched, 0) AS unwatched_count, COALESCE(t.started, 0) AS started,
                    (SELECT a FROM (SELECT f.rank, f.id,
                        COALESCE(CASE WHEN \(seen("f.item_id")) THEN f.item_id END,
                            (SELECT item.id FROM collection_movie cm JOIN item ON item.id = cm.item_id
                                WHERE cm.collection_id = f.collection_id AND \(seen("item.id"))
                                ORDER BY \(CollectionRows.order) LIMIT 1)) AS a
                        FROM playlist_entry f WHERE f.playlist_id = p.id) WHERE a IS NOT NULL ORDER BY rank, id LIMIT 1)
                        AS art_item_id,
                    (SELECT c.id FROM cover c WHERE c.playlist_id = p.id AND (c.item_id IS NULL
                        OR EXISTS (SELECT 1 FROM playlist_entry ce
                                WHERE ce.playlist_id = p.id AND ce.item_id = c.item_id)
                            AND \(seen("c.item_id")))) AS cover_id,
                    (SELECT o.name FROM account_card o
                        WHERE o.id = p.owner_id AND \(ReplicaRows.sees(":profile", "o.id")))
                        AS owner_name,
                    EXISTS (SELECT 1 FROM smart_list l WHERE l.playlist_id = p.id) AS smart
                FROM playlist p
                    LEFT JOIN (SELECT r.playlist_id, COUNT(*) AS n, COALESCE(SUM(r.runtime_ms), 0) AS ms,
                            SUM(NOT COALESCE(w.watched, 0)) AS unwatched, MAX(COALESCE(w.position_ms, 0) > 0) AS started
                        FROM \(order) r
                            LEFT JOIN watch_state w ON w.account_id = :profile AND w.item_id = r.item_id
                        WHERE \(seen("r.item_id")) GROUP BY r.playlist_id) t ON t.playlist_id = p.id
                WHERE \(condition)) q
                ORDER BY q.name COLLATE NOCASE, q.id
                """, arguments: ["profile": profile, "playlist": id, "kind": kind?.rawValue])
        return rows.compactMap { row in
            guard let kind = PlaylistKind(rawValue: row["kind"]),
                let access = Components.Schemas.PlaylistAccess(rawValue: row["access"])
            else { return nil }
            let owned = access == .owner
            let id: UID = row["id"]
            let count: Int = row["item_count"]
            let unwatched: Int = row["unwatched_count"]
            let step = WatchStep.container(total: count, watched: count - unwatched, started: row["started"])
            return Playlist(
                id: id, profileId: row["owner"], name: row["name"], access: access,
                shared: !owned || row["any_share"], smart: row["smart"], ownerName: owned ? nil : row["owner_name"],
                kind: kind,
                itemCount: count, unwatchedCount: kind == .music ? nil : unwatched,
                watchStep: kind == .music ? nil : Components.Schemas.Playlist.WatchStepPayload(value1: step.percent),
                durationMs: row["duration_ms"], artItemId: row["art_item_id"],
                lastPlayedAt: (row["last_played_at"] as Int64?).map(ReplicaRows.instant), posterUrl: row["poster_url"],
                imageUrl: (row["cover_id"] as UID?).map { "/api/v2/profiles/\(profile)/playlists/\(id)/image?v=\($0)" },
                createdAt: ReplicaRows.instant(row["created_at"]), modifiedAt: ReplicaRows.instant(row["modified_at"]),
                createdBy: row["created_by"], modifiedBy: row["modified_by"])
        }
    }

    /// The playlist's entries in rank order, as listPlaylistEntries answers:
    /// positions count every entry, and a kid, or an adult hiding kids'
    /// content, gets only those standing for a row it may see.
    static func entries(_ db: Database, profile: UID, playlist: UID) throws -> [PlaylistEntry] {
        let totals = try totals(db, profile: profile, playlist: playlist)
        let narrowed =
            try Int.fetchOne(
                db, sql: "SELECT browse_mode FROM profile_audience WHERE account_id = ?", arguments: [profile])
            != 0
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, e.playlist_id, e.item_id, e.collection_id, e.edition_id, e.rank, e.added_at, e.created_at,
                    e.modified_at, e.created_by, e.modified_by, i.kind,
                    ROW_NUMBER() OVER (ORDER BY e.rank, e.id) - 1 AS position
                FROM playlist_entry e LEFT JOIN item i ON i.id = e.item_id WHERE e.playlist_id = ? ORDER BY e.rank, e.id
                """, arguments: [playlist]
        ).filter { !narrowed || totals[$0["id"]] != nil }
        let itemIds = rows.compactMap { $0["item_id"] as UID? }
        let items = try catalogItems(db, profile, itemIds)
        let songs = try songs(db, profile, itemIds)
        let albums = try albums(db, profile, itemIds)
        let artists = try artists(db, profile, itemIds)
        let videos = try videos(db, profile, itemIds)
        let collections = try CollectionRows.collections(
            db, ids: rows.compactMap { $0["collection_id"] as UID? }, profile: profile)
        return try rows.compactMap { row -> PlaylistEntry? in
            let id: UID = row["id"]
            let total = totals[id] ?? EntryRows()
            var entry = PlaylistEntry(
                id: id, playlistId: row["playlist_id"], position: row["position"], rank: row["rank"], kind: .movie,
                itemCount: total.count, durationMs: total.ms, addedAt: ReplicaRows.instant(row["added_at"]),
                createdAt: ReplicaRows.instant(row["created_at"]), modifiedAt: ReplicaRows.instant(row["modified_at"]),
                createdBy: row["created_by"], modifiedBy: row["modified_by"])
            if let collectionId: UID = row["collection_id"] {
                // One the replica lacks is gone, and the server's cascade takes its entries.
                guard var collection = collections[collectionId] else { return nil }
                collection.movieCount = total.count
                collection.watchStep = CollectionRows.step(collection)
                (entry.kind, entry.collectionId, entry.collection) = (.collection, collectionId, collection)
                entry.watchStep = entryStep(.collection, total)
                return entry
            }
            guard let itemId: UID = row["item_id"],
                let kind = (row["kind"] as String?).flatMap(Components.Schemas.PlaylistEntryKind.init)
            else { return nil }
            (entry.itemId, entry.kind, entry.watchStep) = (itemId, kind, entryStep(kind, total))
            if let edition: UID = row["edition_id"] {
                entry.editionId = edition
                entry.editionName = try Editions.name(of: edition, item: itemId, db)
            }
            switch kind {
            case .song: entry.song = songs[itemId]
            case .album: entry.album = albums[itemId]
            case .artist: entry.artist = artists[itemId]
            case .video: entry.video = videos[itemId]
            case .channel:
                entry.channel = try YouTubeRows.channels(db, profile, id: itemId, audience: .open).first
            default: (entry.item, entry.show) = (items[itemId]?.item, items[itemId]?.show)
            }
            return entry
        }
    }

    /// What playing the playlist plays to the profile, as listPlaylistPlayOrder answers.
    static func playOrder(_ db: Database, profile: UID, playlist: UID) throws -> [PlayOrderRow] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT r.entry_id, r.item_id, i.kind, r.edition_id, r.runtime_ms
                FROM \(PlaylistRows.playlistOrderTable) r
                JOIN item i ON i.id = r.item_id
                WHERE \(seen("r.item_id"))
                ORDER BY r.seq
                """, arguments: ["playlist": playlist, "profile": profile])
        let ids = rows.map { $0["item_id"] as UID }
        let songs = try songs(db, profile, ids)
        let videos = try videos(db, profile, ids)
        let items = try catalogItems(db, profile, ids)
        var names: [UID: String?] = [:]
        return try rows.compactMap { row -> PlayOrderRow? in
            let itemId: UID = row["item_id"]
            guard let kind = Components.Schemas.PlaylistEntryKind(rawValue: row["kind"]) else { return nil }
            var out = PlayOrderRow(entryId: row["entry_id"], itemId: itemId, kind: kind, durationMs: row["runtime_ms"])
            if let edition: UID = row["edition_id"] {
                if names[edition] == nil { names[edition] = try Editions.name(of: edition, item: itemId, db) }
                (out.editionId, out.editionName) = (edition, names[edition] ?? nil)
            }
            if let song = songs[itemId] {
                (out.song, out.durationMs) = (song, song.durationMs)
            } else if let video = videos[itemId] {
                out.video = video
            } else {
                (out.item, out.show) = (items[itemId]?.item, items[itemId]?.show)
            }
            return out
        }
    }

    /// Movies, shows, seasons and episodes by id, each with the show above a season or episode.
    private static func catalogItems(_ db: Database, _ profile: UID, _ ids: [UID]) throws -> [UID: (
        item: Item, show: Item?
    )] {
        let shows = Dictionary(
            uniqueKeysWithValues: try Row.fetchAll(
                db,
                sql: """
                    SELECT i.id,
                        COALESCE((SELECT p.parent_id FROM item p WHERE p.id = i.parent_id AND p.kind = 'season'),
                            i.parent_id) AS show_id
                    FROM item i WHERE i.kind IN ('season', 'episode')
                        AND i.id IN (SELECT unhex(value, '-') FROM json_each(?))
                    """, arguments: [ReplicaRows.json(ids)]
            ).compactMap { row in (row["show_id"] as UID?).map { (row["id"] as UID, $0) } })
        let all = try ReplicaRows.items(db, ids: ids + shows.values, for: profile)
        let items = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.mapValues { item in (item, shows[item.id].flatMap { items[$0] }) }
    }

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

/// Each entry's rows and step, as listPlaylistEntries answers them.
extension PlaylistRows {
    /// One entry's rows the profile may see, as the server's EntryTotals and EntriesWatch count them: how many
    /// and their runtime; how many are watched and whether one has a resume position; and the furthest
    /// position with the runtime it is a share of, which describe a lone row.
    private struct EntryRows {
        var count = 0
        var ms: Int64 = 0
        var watched = 0
        var started = false
        var positionMs: Int64 = 0
        var runtimeMs: Int64?
    }

    private static func totals(_ db: Database, profile: UID, playlist: UID) throws -> [UID: EntryRows] {
        Dictionary(
            uniqueKeysWithValues: try Row.fetchAll(
                db,
                sql: """
                    SELECT r.entry_id, COUNT(*) AS n, COALESCE(SUM(r.runtime_ms), 0) AS ms,
                        COALESCE(SUM(w.watched), 0) AS watched, COALESCE(MAX(w.position_ms > 0), 0) AS started,
                        COALESCE(MAX(w.position_ms), 0) AS position_ms, MAX(w.runtime_ms) AS runtime_ms
                    FROM \(PlaylistRows.playlistOrderTable) r
                        LEFT JOIN \(ReplicaRows.watchStateTable) w ON w.account_id = :profile AND w.item_id = r.item_id
                    WHERE \(seen("r.item_id"))
                    GROUP BY r.entry_id
                    """, arguments: ["playlist": playlist, "profile": profile]
            ).map { row -> (UID, EntryRows) in
                let rows = EntryRows(
                    count: row["n"], ms: row["ms"], watched: row["watched"], started: row["started"],
                    positionMs: row["position_ms"], runtimeMs: row["runtime_ms"])
                return (row["entry_id"] as UID, rows)
            })
    }

    /// The server's step of an entry of `kind` (its entryStep): a movie, episode or video by its lone row, a
    /// container by its rows, 100 with no row; none for music.
    private static func entryStep(
        _ kind: Components.Schemas.PlaylistEntryKind, _ rows: EntryRows
    ) -> Components.Schemas.PlaylistEntry.WatchStepPayload? {
        if [.song, .album, .artist].contains(kind) { return nil }
        let lone = [.movie, .episode, .video].contains(kind) && rows.count > 0
        let step =
            lone
            ? WatchStep.title(watched: rows.watched > 0, positionMs: rows.positionMs, durationMs: rows.runtimeMs)
            : WatchStep.container(total: rows.count, watched: rows.watched, started: rows.started)
        return Components.Schemas.PlaylistEntry.WatchStepPayload(value1: step.percent)
    }
}
