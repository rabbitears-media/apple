import GRDB

/// What the server shows of each item, read from the synced shown_* tables.
/// A snapshot without them ships views that hold the same rows; each
/// missing table becomes a view of its name over those, so every read runs
/// unchanged on either snapshot. Each snapshot is a file of its own, so a
/// later one that ships the tables keeps them.
enum ReplicaShown {
    /// Each shown table by the select of the shipped view that holds its rows.
    static let fallbacks: KeyValuePairs<String, String> = [
        "shown_metadata": """
        SELECT item_id, provider, provider_id, status, title, overview, release_date, runtime_minutes, content_rating,
            poster_path, backdrop_path, external_id, poster_from, backdrop_from FROM item_shown
        """,
        "shown_genre": "SELECT DISTINCT item_id, genre_id FROM item_genre_shown",
        "shown_keyword": "SELECT item_id, keyword_id FROM item_keyword_shown",
    ]

    /// Makes a view of each shown table the replica lacks; one it holds, as a table or view, is left as it is.
    static func install(_ db: Database) throws {
        for (table, select) in fallbacks {
            let held = try Bool.fetchOne(
                db, sql: "SELECT count(*) > 0 FROM main.sqlite_schema WHERE name = ?", arguments: [table])
            if held != true { try db.execute(sql: "CREATE VIEW main.\(table) AS \(select)") }
        }
    }
}

extension Replica {
    /// The column of `sync_state` for when the replica last caught up, in Unix milliseconds; null in one
    /// kept from before the column until it next does.
    static let syncedAt = "synced_at INTEGER"

    /// The kit's own objects in a replica file, over whatever it already holds: when it last caught up, its
    /// people's filtered views, the stand-ins of shown tables and skip segments, and the search index's keys.
    /// True when people moved.
    @discardableResult
    static func installOwn(_ db: Database) throws -> Bool {
        let state = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('sync_state', 'main')")
        if !state.isEmpty, !state.contains("synced_at") {
            try db.execute(sql: "ALTER TABLE main.sync_state ADD COLUMN \(syncedAt)")
        }
        try ReplicaShown.install(db)
        try ReplicaSkipSegments.install(db)
        let moved = try ReplicaPeople.install(db)
        try ReplicaSearch.install(db)
        return moved
    }
}
