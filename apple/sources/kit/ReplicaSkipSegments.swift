import GRDB

/// What a snapshot from a server older than 0.60.0 lacks for Skip Intro and Skip Credits, put in so every
/// read runs unchanged on it: media_segment as an empty view of its name, and account's intro_skip and
/// credits_skip as NULL columns, which read as a profile that never chose. Runs before account moves under
/// its private name; one already moved without them fails `dropOutdated`, so a snapshot replaces it.
enum ReplicaSkipSegments {
    static func install(_ db: Database) throws {
        func held(_ name: String, type: String? = nil) throws -> Bool {
            try Bool.fetchOne(
                db, sql: "SELECT count(*) > 0 FROM main.sqlite_schema WHERE name = ? AND type = COALESCE(?, type)",
                arguments: [name, type]) == true
        }
        if try !held("media_segment") {
            try db.execute(
                sql: """
                    CREATE VIEW main.media_segment AS SELECT NULL AS id, NULL AS media_file_id, NULL AS kind,
                        NULL AS start_ms, NULL AS end_ms, NULL AS source WHERE 0
                    """)
        }
        guard try held("account", type: "table") else { return }
        let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('account', 'main')")
        for column in ["intro_skip", "credits_skip"] where !columns.contains(column) {
            try db.execute(sql: "ALTER TABLE main.account ADD COLUMN \(column) TEXT")
        }
    }
}
