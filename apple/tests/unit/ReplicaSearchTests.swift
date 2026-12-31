import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class ReplicaSearchTests: XCTestCase {
    private var db: DatabaseQueue!

    override func setUpWithError() throws {
        db = try DatabaseQueue()
        try db.write { try $0.execute(sql: SyncFixture.schema) }
    }

    private func item(
        _ id: UID, _ kind: String, _ parsed: String, shown: String? = nil, season: Int? = nil, episode: Int? = nil
    ) throws {
        try db.write { db in
            try db.execute(
                sql: "INSERT INTO item(id, kind, parsed_title, season_number, episode_number) VALUES (?, ?, ?, ?, ?)",
                arguments: [id, kind, parsed, season, episode])
            if let shown {
                try db.execute(
                    sql: "INSERT INTO shown_metadata(item_id, title) VALUES (?, ?)", arguments: [id, shown])
            }
        }
    }

    private func build() throws { try db.write(ReplicaSearch.build) }

    private func items(_ query: String) throws -> [UID] {
        try db.read { try ReplicaSearch.items(matching: query, in: $0) }
    }

    /// The index's rows the query finds, stale ones too, which the title test of a search hides.
    private func indexed(_ query: String) throws -> Int {
        try db.read {
            try Int.fetchOne(
                $0, sql: "SELECT count(*) FROM fts_item WHERE fts_item MATCH ?", arguments: ["\"\(query)\""])
        } ?? 0
    }

    func testAnyPartOfATitleMatchesAndTitlesStartingWithTheQueryComeFirst() throws {
        try item(1, "movie", "The Antenna")
        try item(2, "movie", "antenna two")
        try item(3, "show", "Bunny")
        try item(4, "movie", "Zebra", shown: "Antenna Rising")
        try item(5, "movie", "Ant Farm")
        try item(6, "movie", "Plantation")
        try build()

        XCTAssertEqual(try items("ant"), [5, 4, 2, 6, 1], "prefixes by title shown, then the rest by title shown")
        XCTAssertEqual(try items("tenn"), [4, 2, 1])
        XCTAssertEqual(try items("unn"), [3])
    }

    func testMatchingIgnoresCase() throws {
        try item(1, "movie", "Antenna")
        try item(2, "show", "Bunny", shown: "WAVELENGTH")
        try build()

        XCTAssertEqual(try items("ANTENNA"), [1])
        XCTAssertEqual(try items("wavel"), [2])
    }

    func testAQueryShorterThanThreeCharactersStillFindsSubstrings() throws {
        try item(1, "movie", "Antenna")
        try item(2, "movie", "Xen")
        try item(3, "movie", "Bunny")
        try build()

        XCTAssertEqual(try items("en"), [1, 2])
        XCTAssertEqual(try items("X"), [2])
    }

    func testEpisodesMatchByShownTitleOnlyAndOtherKindsNever() throws {
        try item(1, "episode", "Antenna", shown: "Pilot", season: 1, episode: 2)
        try item(2, "episode", "Antenna", shown: "Pilot Light", season: 1, episode: 1)
        try item(3, "season", "Pilot Season")
        try item(4, "song", "Pilot Song")
        try build()

        XCTAssertEqual(try items("Antenna"), [])
        XCTAssertEqual(try items("pilot"), [2, 1], "by title, then season and episode")
    }

    func testPeopleMatchByNameWithPrefixesFirst() throws {
        try db.write { db in
            try db.execute(
                sql: "INSERT INTO person(id, name) VALUES (?, 'Sam Antonio'), (?, 'antonia'), (?, 'Bo')",
                arguments: [UID.n(1), UID.n(2), UID.n(3)])
        }
        try build()

        let people = try db.read { try ReplicaSearch.people(matching: "anto", in: $0) }
        XCTAssertEqual(people, [2, 1])
    }

    func testUpdateReindexesChangedAndDeletedRows() throws {
        try item(1, "movie", "Antenna")
        try item(2, "movie", "Bunny")
        try db.write { try $0.execute(sql: "INSERT INTO person(id, name) VALUES (\(sqlID(7)), 'Sam')") }
        try build()
        try db.write { db in
            try db.execute(sql: "UPDATE item SET parsed_title = 'Cable' WHERE id = \(sqlID(1))")
            try db.execute(
                sql: "INSERT INTO shown_metadata(item_id, title) VALUES (?, 'Cabled')", arguments: [UID.n(2)])
            try db.execute(sql: "INSERT INTO item(id, kind, parsed_title) VALUES (\(sqlID(3)), 'movie', 'Cables')")
            try db.execute(sql: "UPDATE person SET name = 'Robin' WHERE id = \(sqlID(7))")
        }
        XCTAssertEqual(try items("cab"), [], "the index, not the tables, finds candidates")

        try db.write { db in
            try db.execute(sql: "DELETE FROM item WHERE id = \(sqlID(3))")
            try ReplicaSearch.update(
                in: db,
                changed: [
                    "item": [UID.n(1).databaseValue, UID.n(3).databaseValue],
                    "shown_metadata": [UID.n(2).databaseValue], "person": [UID.n(7).databaseValue],
                ])
        }

        XCTAssertEqual(try items("cab"), [1, 2])
        XCTAssertEqual(try items("ant"), [])
        XCTAssertEqual(try indexed("ant"), 0, "no row is left of the old title")
        XCTAssertEqual(try db.read { try ReplicaSearch.people(matching: "rob", in: $0) }, [7])
    }

    func testAMetadataRowAloneReindexesNothingWhereTheServerShipsShownMetadata() throws {
        try item(1, "movie", "Antenna")
        try build()
        try db.write { db in
            try db.execute(sql: "UPDATE item SET parsed_title = 'Cable'")
            try ReplicaSearch.update(in: db, changed: ["item_metadata": [UID.n(1).databaseValue]])
        }

        XCTAssertEqual(try indexed("cable"), 0, "a changed title comes as a shown_metadata row")
    }

    func testMusicAndYouTubeListingsTakeTheirCandidatesFromTheIndex() async throws {
        let fixture = ReplicaFixture()
        defer { fixture.remove() }
        let replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.library(3, "music")
            try db.library(4, "youtube")
            try db.artist(40, "Dune Band")
            try db.album(41, "Dunes", artist: 40)
            try db.song(42, "Dune Song", album: 41, track: 1)
            try db.channel(50, "Dune Works")
            try db.video(51, "Dune walk", channel: 50)
        }
        let listed = { (query: String) in
            try await replica.read { db in
                let music = MusicRows.Filter(query: query)
                return [
                    try MusicRows.artists(db, 1, music).0.map(\.id), try MusicRows.albums(db, 1, music).0.map(\.id),
                    try MusicRows.songs(db, 1, music).0.map(\.id),
                    try YouTubeRows.channels(db, 1, query: query).map(\.id),
                    try YouTubeRows.videos(db, 1, .init(query: query)).0.map(\.id),
                ]
            }
        }
        let all: [[UID]] = [[40], [41], [42], [50], [51]]
        let indexed = try await listed("dune")
        XCTAssertEqual(indexed, all)

        try await replica.seed { try $0.execute(sql: "DELETE FROM fts_item") }

        let unindexed = try await listed("dune")
        XCTAssertEqual(unindexed, [[], [], [], [], []], "the index, not the tables, finds candidates")
        let short = try await listed("du")
        XCTAssertEqual(short, all, "a query too short for a trigram reads the tables")
    }

    func testAnIndexBuiltWithoutKeysIsBuiltAgainOnInstall() throws {
        try item(1, "movie", "Antenna")
        try db.write { db in
            try db.execute(
                sql: """
                    CREATE VIRTUAL TABLE fts_item USING fts5(item_id UNINDEXED, parsed_title, title,
                        tokenize = 'trigram', content = '', contentless_delete = 1, contentless_unindexed = 1);
                    CREATE VIRTUAL TABLE fts_person USING fts5(person_id UNINDEXED, name,
                        tokenize = 'trigram', content = '', contentless_delete = 1, contentless_unindexed = 1);
                    INSERT INTO fts_item(item_id, parsed_title) SELECT id, parsed_title FROM item;
                    """)
            try ReplicaSearch.install(db)
            try db.execute(sql: "UPDATE item SET parsed_title = 'Cable'")
            try ReplicaSearch.update(in: db, changed: ["item": [UID.n(1).databaseValue]])
        }

        XCTAssertEqual(try items("cable"), [1])
        XCTAssertEqual(try indexed("ant"), 0)
    }

    func testOneApplyReindexesMoreChangedRowsThanOneStatementTakes() throws {
        let ids = (1...1_200).map(UID.n)
        try db.write { db in
            for id in ids {
                try db.execute(
                    sql: "INSERT INTO item(id, kind, parsed_title) VALUES (?, 'movie', 'Antenna')", arguments: [id])
            }
            try ReplicaSearch.build(in: db)
            try db.execute(sql: "UPDATE item SET parsed_title = 'Cable'")
            try ReplicaSearch.update(in: db, changed: ["item": ids.map(\.databaseValue)])
        }

        XCTAssertEqual(try items("cable").count, 1_200)
        XCTAssertEqual(try items("antenna"), [])
    }

    func testAChangedServerSettingReindexesEveryTitle() throws {
        try item(1, "movie", "Antenna", shown: "Cable")
        try build()
        try db.write { db in
            try db.execute(sql: "UPDATE server_info SET metadata_mode = 'local'")
            try db.execute(sql: "DELETE FROM shown_metadata")
        }

        try db.write { try ReplicaSearch.update(in: $0, changed: ["server_info": [1.databaseValue]]) }

        XCTAssertEqual(try items("cable"), [], "the server no longer shows the remote title")
        XCTAssertEqual(try items("antenna"), [1])
    }
}
