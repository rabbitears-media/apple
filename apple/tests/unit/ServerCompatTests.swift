import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension ReplicaFixture {
    /// The server's seeded test fixture as server 0.58.0 ships it: the same rows, without the shown_* tables
    /// whose rows its views hold, and without the segments and each profile's skip modes of 0.60.0.
    func v058File() throws -> URL {
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let file = downloads.appending(path: "\(UUID().uuidString).part")
        let modes = /,'[a-z]+','[a-z]+',(\d+),(\d+)\);$/
        let rows = ReplicaSchema.sample.split(separator: "\n")
            .filter { !$0.hasPrefix("INSERT INTO shown_") && !$0.hasPrefix("INSERT INTO media_segment") }
            .map { row in
                row.hasPrefix("INSERT INTO account VALUES") ? row.replacing(modes) { ",\($0.1),\($0.2));" } : row
            }
        try DatabaseQueue(path: file.path(percentEncoded: false)).write { db in
            try db.execute(sql: ReplicaSchema058.v1)
            try db.execute(sql: rows.joined(separator: "\n"))
        }
        return file
    }
}

/// A snapshot from a server older than the spec, which ships the views the shown_* tables replace, reads
/// as one that ships the tables.
final class ServerCompatTests: XCTestCase {
    private let fixture = ReplicaFixture()
    private let other = ReplicaFixture()

    override func tearDown() {
        fixture.remove()
        other.remove()
    }

    private func v058() throws -> Replica {
        let replica = try other.open()
        try replica.adopt(other.v058File(), prepare: ReplicaSearch.build)
        return replica
    }

    /// What each screen reads for every profile, as text: TV, Movies, Music, YouTube and the libraries'
    /// tabs, detail with credits and people, search, collections, playlists, downloads, occasions and Home.
    private static func screens(_ db: Database) throws -> [String] {
        var out: [String] = []
        func add(_ name: String, _ value: Any) { out.append("\(name): \(value)") }
        let profiles = try UID.fetchAll(db, sql: "SELECT id FROM account ORDER BY id")
        XCTAssertGreaterThan(profiles.count, 2, "the sample has profiles")
        add("home rows", try HomeRowSetting.read(db, profiles: profiles).map { "\($0)" }.sorted())
        for profile in profiles {
            for query in ["", "a", "lan", "the"] {
                let found = try CatalogModel.search(query, 20, profile, db)
                add(
                    "\(profile) search \(query)",
                    [found.movies, found.shows, found.episodes].map { $0.map(\.id) } + [found.people.map(\.id)])
            }
            let items = try ReplicaRows.items(
                db, "i.id \(ReplicaRows.browsedBy) ORDER BY \(ReplicaRows.titleOrder)", [profile], for: profile)
            add("\(profile) catalog", items)
            add("\(profile) editions", try CatalogModel.editions(db).runtimes.map { "\($0)" }.sorted())
            add("\(profile) members", try CatalogModel.members(profile, db).map { "\($0)" }.sorted())
            for item in items {
                add(
                    "\(item.id) credits",
                    try Row.fetchAll(
                        db, sql: "SELECT * FROM \(ReplicaRows.shownCredits) c WHERE c.item_id = ? ORDER BY c.id",
                        arguments: [item.id]))
                let target = DownloadTarget(scope: .item, id: item.id, name: "", standing: false)
                add("\(item.id) download", try DownloadRows.titles(of: target, profile: profile, db) as Any)
            }
            var all = MusicRows.Filter()
            all.limit = MusicRows.Filter.all
            add("\(profile) artists", try MusicRows.artists(db, profile, all))
            add("\(profile) albums", try MusicRows.albums(db, profile, all))
            add("\(profile) songs", try MusicRows.songs(db, profile, all))
            add("\(profile) music genres", try MusicRows.genres(db, profile))
            add("\(profile) channels", try YouTubeRows.channels(db, profile))
            add("\(profile) videos", try YouTubeRows.videos(db, profile, YouTubeRows.VideoFilter()))
            add("\(profile) collections", try CollectionRows.list(db, profile: profile))
            for collection in try CollectionRows.list(db, profile: profile) {
                add("\(collection.id) movies", try CollectionRows.movies(db, profile: profile, of: collection.id))
            }
            for playlist in try PlaylistRows.playlists(db, profile: profile) {
                add("\(playlist.id) playlist", playlist)
                add("\(playlist.id) entries", try PlaylistRows.entries(db, profile: profile, playlist: playlist.id))
                add("\(playlist.id) order", try PlaylistRows.playOrder(db, profile: profile, playlist: playlist.id))
            }
            add(
                "\(profile) occasions",
                try Row.fetchAll(db, sql: "SELECT * FROM \(OccasionsModel.memberTable) ORDER BY 1, 2"))
        }
        return out
    }

    func testEveryScreenReadsTheSameRowsFromEitherServersSnapshot() async throws {
        let current = try fixture.v1(sample: true)
        let older = try v058()
        let shipped = try await current.read(Self.screens)
        let shown = try await older.read(Self.screens)
        XCTAssertEqual(shown.count, shipped.count)
        for (old, new) in zip(shown, shipped) { XCTAssertEqual(old, new) }
        XCTAssertTrue(shipped.contains { $0.contains("channels: [") && !$0.hasSuffix("channels: []") })
    }

    func testTheOlderSnapshotHoldsEveryTableViewAndColumnTheKitReads() throws {
        let older = try v058()
        XCTAssertFalse(older.dropOutdated())
        XCTAssertFalse(older.isEmpty)
    }

    func testTheOlderSnapshotHasNoSegmentsAndNoProfileSkipModes() async throws {
        let older = try v058()
        let (files, modes) = try await older.read { db in
            let files = try UID.fetchAll(db, sql: "SELECT id FROM media_file")
            let segments = try files.flatMap { try MediaSummary.read($0, db)?.segments ?? [] }
            let profiles = try UID.fetchAll(db, sql: "SELECT id FROM account")
            let modes = try profiles.map { try SegmentSkips.modes($0, db) }
            return (segments, modes.flatMap { [$0.intro, $0.credits] })
        }
        XCTAssertEqual(files, [])
        XCTAssertFalse(modes.isEmpty)
        XCTAssertEqual(Set(modes.map { $0 == nil }), [true], "every profile reads as one that never chose")
    }

    func testAReplicaAnOlderBuildAdoptedFromTheOlderServerOpensWithTheShownViews() async throws {
        let directory = other.directory
        let replica = try other.open()
        // As an older build adopts it: with no shown views of its own.
        try replica.adopt(other.v058File()) { db in
            for (table, _) in ReplicaShown.fallbacks { try db.execute(sql: "DROP VIEW IF EXISTS \(table)") }
        }
        replica.close()
        let reopened = Replica(directory: directory)
        try reopened.open()
        XCTAssertFalse(reopened.dropOutdated())
        let titles = try await reopened.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM shown_metadata") }
        XCTAssertEqual(titles, 11)
        reopened.close()
    }

    func testASnapshotThatShipsTheTablesAfterOneThatDidNotKeepsThem() async throws {
        let replica = try fixture.open()
        try replica.adopt(fixture.v058File(), prepare: ReplicaSearch.build)
        try replica.adopt(fixture.v1File(sample: true), prepare: ReplicaSearch.build)
        let kinds = try await replica.read {
            try String.fetchAll($0, sql: "SELECT type FROM sqlite_schema WHERE name LIKE 'shown\\_%' ESCAPE '\\'")
        }
        XCTAssertEqual(
            kinds.filter { $0 != "index" }, ["table", "table", "table", "view"], "shown_credit is a view from 0.64.0")
        try replica.adopt(fixture.v058File(), prepare: ReplicaSearch.build)
        let back = try await replica.read {
            try String.fetchAll(
                $0, sql: "SELECT type FROM sqlite_schema WHERE name LIKE 'shown\\_%' ESCAPE '\\' AND type <> 'index'")
        }
        XCTAssertEqual(back, ["view", "view", "view"], "shown_credit, which nothing reads, needs no stand-in")
    }

    /// How a server names the credits it shows: in a table, as before 0.64.0; in the view that stands for it once
    /// retired; or not at all.
    private static let shownCredit = [
        "table": "",
        "view": "DROP TABLE shown_credit; CREATE VIEW shown_credit AS SELECT id AS credit_id FROM credit_shown;",
        "absent": "DROP TABLE shown_credit;",
    ]

    /// A replica of one film crediting Ana Ortiz, whose server names shown credits as `shape` says.
    private func crediting(_ shape: String, in fixture: ReplicaFixture) throws -> Replica {
        try fixture.v1 { db in
            // The triggers stand for the server's own writes to the tables.
            for op in ["INSERT", "DELETE", "UPDATE"] { try db.execute(sql: "DROP TRIGGER shows_server_info_\(op)") }
            try db.execute(
                sql: "DROP VIEW shown_credit; CREATE TABLE shown_credit (credit_id BLOB, PRIMARY KEY (credit_id));")
            try db.account(1, "Avery")
            try db.item(20, "movie", "Dune")
            try db.execute(
                sql: """
                    INSERT INTO person(id, name) VALUES (\(sqlID(30)), 'Ana Ortiz');
                    INSERT INTO credit(id, item_id, person_id, kind, character, job, department, position)
                        VALUES (\(sqlID(31)), \(sqlID(20)), \(sqlID(30)), 'cast', 'Chani', '', '', 0);
                    INSERT INTO shown_credit VALUES (\(sqlID(31)));
                    \(Self.shownCredit[shape] ?? "")
                    """)
        }
    }

    @MainActor
    func testCreditsFollowTheMetadataSettingHoweverTheServerNamesShownCredits() async throws {
        for shape in Self.shownCredit.keys.sorted() {
            let fixture = ReplicaFixture()
            addTeardownBlock { fixture.remove() }
            let replica = try crediting(shape, in: fixture)
            replica.viewer = 1
            XCTAssertFalse(replica.dropOutdated(), shape)
            let held = try await replica.read {
                try String.fetchOne($0, sql: "SELECT type FROM sqlite_schema WHERE name = 'shown_credit'")
            }
            XCTAssertEqual(held ?? "absent", shape, "the kit adds no stand-in")
            let transport = SyncTransport()
            let catalog = CatalogModel(
                client: ServerEndpoint.default.client(token: "t", transport: transport), replica: replica,
                profileId: 1)
            let engine = SyncEngine(
                replica: replica, endpoint: .default, token: "t", transport: transport, flush: {}, signOut: {})
            func expectShown(_ shown: Bool, _ message: String) async {
                let cast = await catalog.credits(20)?.cast.map(\.name)
                XCTAssertEqual(cast, shown ? ["Ana Ortiz"] : [], "\(shape): \(message)")
                let person = await catalog.person(30)
                XCTAssertEqual(person?.1.map(\.id) ?? [], shown ? [20] : [], "\(shape): \(message)")
            }
            await expectShown(true, "remote metadata")

            // A server that still keeps the table sends its rows, whatever this replica holds under the name.
            let settings = [("local", "only"), ("local", "preferred"), ("local", "only"), ("remote", "only")]
            for (index, (source, mode)) in settings.enumerated() {
                let (version, shown) = (Int64(index + 2), (source, mode) != ("local", "only"))
                let key = "[[\(SyncFixture.id(31))]]"
                transport.routes.respond = { _ in
                    (
                        .ok,
                        SyncFixture.diff(
                            version: version,
                            tables: [
                                .init(
                                    "server_info", #"["id","name","metadata_source","metadata_mode"]"#,
                                    #"[[1,"Home","\#(source)","\#(mode)"]]"#)
                            ] + (shown ? [.init("shown_credit", #"["credit_id"]"#, key)] : []),
                            tombstones: shown ? [] : [("shown_credit", key)])
                    )
                }
                try await engine.catchUp()
                let at = try await replica.read { try Int64.fetchOne($0, sql: "SELECT version FROM sync_state") }
                XCTAssertEqual(at, version, shape)
                await expectShown(shown, "\(source) \(mode)")
            }

            try await replica.seed { try $0.execute(sql: "DELETE FROM server_info") }
            await expectShown(false, "a server that names no setting")
            replica.close()
            let relaunched = try fixture.open()
            XCTAssertFalse(relaunched.dropOutdated(), "\(shape): kept by the next launch")
        }
    }

    /// What is on screen reads the credits again when the server shows others.
    @MainActor
    func testAChangeOfTheMetadataSettingReloadsTheCatalog() {
        let setting = Replica.Changes(rows: ["server_info": [[1.databaseValue]]])
        XCTAssertTrue(setting.perGroup.contains { CatalogModel.reads($0) })
    }

    func testTitlesOfAPersonAreFoundByThePersonsCredits() async throws {
        let replica = try fixture.v1(sample: true)
        let plans = try await replica.read { db in
            try [
                "SELECT c.id FROM \(ReplicaRows.shownCredits) c WHERE c.person_id = ?",
                "SELECT c.id FROM \(ReplicaRows.shownCredits) c JOIN profile_item v ON v.item_id = c.item_id"
                    + " WHERE c.person_id = ?",
            ].map { sql in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: [UID.n(1)])
                    .map { $0["detail"] as String }
            }
        }
        for plan in plans {
            XCTAssertTrue(plan.contains { $0.contains("credit_person (person_id=?)") }, "\(plan)")
            XCTAssertFalse(plan.contains { $0.hasPrefix("SCAN c") || $0.contains("MATERIALIZE") }, "\(plan)")
        }
    }

    /// The older server's diff names the metadata rows, not shown_metadata, when a title changes.
    func testSearchFollowsATitleChangedInTheOlderServersMetadataRows() async throws {
        let older = try v058()
        let id = try await older.read { db in
            try XCTUnwrap(
                UID.fetchOne(
                    db,
                    sql: """
                        SELECT i.id FROM item i JOIN item_metadata l ON l.item_id = i.id AND l.source = 'local'
                        WHERE i.kind = 'movie' ORDER BY i.id LIMIT 1
                        """))
        }
        let none = try await found("Zebrafish", in: older)
        XCTAssertEqual(none, [])
        try await older.seed { db in
            try db.execute(
                sql: "UPDATE item_metadata SET title = 'Zebrafish' WHERE item_id = ? AND source = 'local'",
                arguments: [id])
            try ReplicaSearch.update(in: db, changed: ["item_metadata": [id.databaseValue]])
        }
        let shown = try await older.read {
            try String.fetchOne($0, sql: "SELECT title FROM shown_metadata WHERE item_id = ?", arguments: [id])
        }
        XCTAssertEqual(shown, "Zebrafish", "the server's settings show the local title")
        let titled = try await found("Zebrafish", in: older)
        XCTAssertEqual(titled, [id])
    }

    /// The movies an adult profile's search finds, as the apps read them.
    private func found(_ query: String, in replica: Replica) async throws -> [UID] {
        try await replica.read { db in
            let adult = try UID.fetchOne(db, sql: "SELECT id FROM account WHERE kind = 'adult' ORDER BY id LIMIT 1")
            return try CatalogModel.search(query, 20, XCTUnwrap(adult), db).movies.map(\.id)
        }
    }
}
