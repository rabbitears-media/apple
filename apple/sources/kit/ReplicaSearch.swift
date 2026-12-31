import GRDB
import RabbitEarsAPI

/// Search over the replica as the server's search matches: a case-insensitive
/// substring of a movie's or show's parsed or shown title, or of an
/// episode's shown title, or of a person's name; those starting with the
/// query first, then by title. The full-text tables live in the replica
/// file only, built when a snapshot is adopted and kept by each diff. They
/// narrow the candidates; the server's own `instr(lower(…))` test decides,
/// so non-ASCII case folds as on the server. They index music's and
/// YouTube's titles too, which narrow those listings' matches. Each
/// full-text row's rowid is kept against its id in a `…_key` table, so a
/// diff deletes the row by rowid where the unindexed id column could only
/// be scanned.
public enum ReplicaSearch {
    /// Trigrams match any substring of three characters or more.
    private static let shortest = 3
    /// Changed ids re-indexed per statement.
    private static let chunk = 500

    private static let keys = """
        CREATE TABLE fts_item_key(fts_rowid INTEGER PRIMARY KEY, item_id BLOB NOT NULL UNIQUE);
        CREATE TABLE fts_person_key(fts_rowid INTEGER PRIMARY KEY, person_id BLOB NOT NULL UNIQUE);
        """

    public static func build(in db: Database) throws {
        try db.execute(
            sql: """
                CREATE VIRTUAL TABLE fts_item USING fts5(item_id UNINDEXED, parsed_title, title,
                    tokenize = 'trigram', content = '', contentless_delete = 1, contentless_unindexed = 1);
                CREATE VIRTUAL TABLE fts_person USING fts5(person_id UNINDEXED, name,
                    tokenize = 'trigram', content = '', contentless_delete = 1, contentless_unindexed = 1);
                \(keys)
                """)
        try indexItems(db)
        try indexPeople(db)
    }

    /// Indexes again a replica whose full-text tables predate their keys.
    static func install(_ db: Database) throws {
        guard try db.tableExists("fts_item"), try !db.tableExists("fts_item_key") else { return }
        try db.execute(sql: "DELETE FROM fts_item; DELETE FROM fts_person; \(keys)")
        try indexItems(db)
        try indexPeople(db)
    }

    /// Re-indexes after a diff. `changed` holds, by table, the first key
    /// part of each row written or deleted; a changed `server_info` can
    /// change every shown title.
    public static func update(in db: Database, changed: [String: [DatabaseValue]]) throws {
        if changed["server_info"] != nil {
            try db.execute(sql: "DELETE FROM fts_item; DELETE FROM fts_item_key")
            try indexItems(db)
        } else {
            // A server that ships no shown_metadata names a changed title by its metadata row alone.
            let titled = try db.viewExists("shown_metadata") ? ["item_metadata"] : []
            let items = (["item", "shown_metadata"] + titled).flatMap { changed[$0] ?? [] }
            for ids in chunks(Set(items)) {
                try unindex("fts_item", "item_id", ids, db)
                try indexItems(db, ids)
            }
        }
        for ids in chunks(Set(changed["person"] ?? [])) {
            try unindex("fts_person", "person_id", ids, db)
            try indexPeople(db, ids)
        }
    }

    /// Keys and indexes the titled items of `ids`, or every one.
    private static func indexItems(_ db: Database, _ ids: [DatabaseValue]? = nil) throws {
        let only = ids.map { " AND i.id IN (\(databaseQuestionMarks(count: $0.count)))" } ?? ""
        let kinds = "i.kind IN ('movie', 'show', 'episode', 'artist', 'album', 'song', 'video', 'channel')"
        try db.execute(
            sql: """
                INSERT INTO fts_item_key(item_id) SELECT i.id FROM item i WHERE \(kinds)\(only);
                INSERT INTO fts_item(rowid, item_id, parsed_title, title)
                SELECT k.fts_rowid, i.id, i.parsed_title, s.title FROM fts_item_key k JOIN item i ON i.id = k.item_id
                    LEFT JOIN shown_metadata s ON s.item_id = i.id WHERE \(kinds)\(only)
                """, arguments: .init((ids ?? []) + (ids ?? [])))
    }

    /// Keys and indexes the people of `ids`, or every one.
    private static func indexPeople(_ db: Database, _ ids: [DatabaseValue]? = nil) throws {
        let only = ids.map { " WHERE p.id IN (\(databaseQuestionMarks(count: $0.count)))" } ?? ""
        try db.execute(
            sql: """
                INSERT INTO fts_person_key(person_id) SELECT p.id FROM person p\(only);
                INSERT INTO fts_person(rowid, person_id, name)
                SELECT k.fts_rowid, p.id, p.name FROM fts_person_key k JOIN person p ON p.id = k.person_id\(only)
                """, arguments: .init((ids ?? []) + (ids ?? [])))
    }

    /// Takes `ids` out of `table` by rowid, through its key table, and out of the key table.
    private static func unindex(_ table: String, _ key: String, _ ids: [DatabaseValue], _ db: Database) throws {
        let list = databaseQuestionMarks(count: ids.count)
        try db.execute(
            sql: """
                DELETE FROM \(table) WHERE rowid IN (SELECT fts_rowid FROM \(table)_key WHERE \(key) IN (\(list)));
                DELETE FROM \(table)_key WHERE \(key) IN (\(list))
                """, arguments: .init(ids + ids))
    }

    private static func chunks(_ ids: Set<DatabaseValue>) -> [[DatabaseValue]] {
        let ids = Array(ids)
        return stride(from: 0, to: ids.count, by: chunk).map { Array(ids[$0..<min($0 + chunk, ids.count)]) }
    }

    /// Movies, shows and episodes, in the server's order for search.
    public static func items(matching query: String, in db: Database) throws -> [UID] {
        try UID.fetchAll(
            db,
            sql: """
                SELECT i.id FROM item i LEFT JOIN shown_metadata s ON s.item_id = i.id
                WHERE \(item(matching: query)) ORDER BY \(itemOrder)
                """, arguments: arguments(query))
    }

    public static func people(matching query: String, in db: Database) throws -> [UID] {
        try UID.fetchAll(
            db, sql: "SELECT p.id FROM person p WHERE \(person(matching: query)) ORDER BY \(personOrder)",
            arguments: arguments(query))
    }

    /// The movies, shows and episodes the query finds, over `item i` and its
    /// `shown_metadata s`; it and the orders bind `arguments(query)`.
    static func item(matching query: String) -> String {
        """
        \(candidates("fts_item", "item_id", "i.id", query)) (:q = ''
            OR i.kind IN ('movie', 'show') AND instr(lower(i.parsed_title), lower(:q)) > 0
            OR i.kind IN ('movie', 'show', 'episode') AND instr(lower(s.title), lower(:q)) > 0)
        """
    }

    static let itemOrder = """
        NOT (instr(lower(i.parsed_title), lower(:q)) = 1 OR instr(lower(COALESCE(s.title, '')), lower(:q)) = 1),
            \(ReplicaRows.titleOrder)
        """

    /// The people the query finds, over `person p`.
    static func person(matching query: String) -> String {
        "\(candidates("fts_person", "person_id", "p.id", query)) instr(lower(p.name), lower(:q)) > 0"
    }

    static let personOrder = "instr(lower(p.name), lower(:q)) != 1, p.name COLLATE NOCASE, p.id"

    /// The items whose indexed titles may hold the query bound at `q`, as a
    /// condition on `id` and its AND, to lead a listing's own title test;
    /// none for no query or one too short to hold a trigram.
    static func narrowed(_ id: String, _ query: String?) -> String {
        candidates("fts_item", "item_id", id, query ?? "")
    }

    /// The rows `table` finds for the query bound at `q`, quoted as one FTS5
    /// string, which a trigram table reads as a substring; none for a query
    /// too short to hold a trigram, which every row then meets.
    private static func candidates(_ table: String, _ key: String, _ id: String, _ query: String) -> String {
        guard query.count >= shortest else { return "" }
        let match = #"'"' || replace(:q, '"', '""') || '"'"#
        return "\(id) IN (SELECT \(key) FROM \(table) WHERE \(table) MATCH \(match)) AND"
    }

    static func arguments(_ query: String) -> StatementArguments { ["q": query] }
}
