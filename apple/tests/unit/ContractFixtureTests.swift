import Foundation
import GRDB
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// One of the recorded sets of a real server's answers under `apple/tests/contract/`: the oldest server this
/// build supports, the server it was built for, and that server with fields, enum values, a feature, a replica
/// table and replica columns no client knows. Each file is named by its operationId; `manifest.json` says
/// which request answered it.
enum ContractSet: String, CaseIterable {
    case oldest = "0.60.0"
    case current
    case future

    struct Answer: Decodable {
        let file: String
        let operationId: String
        let method: String
        let path: String
        let status: Int
    }

    private final class Token {}

    var directory: URL {
        Bundle(for: Token.self).url(forResource: "contract", withExtension: nil)!.appending(path: rawValue)
    }

    func text(_ file: String) throws -> String {
        try String(contentsOf: directory.appending(path: file), encoding: .utf8)
    }

    var answers: [Answer] {
        get throws {
            struct Manifest: Decodable { let files: [Answer] }
            return try JSONDecoder().decode(
                Manifest.self, from: Data(contentsOf: directory.appending(path: "manifest.json"))
            )
            .files
        }
    }

    /// The JSON answers that succeeded as RoutingTransport's routes, "METHOD /path" below /api/v2 without the
    /// query; of getSyncChanges only the first page, which `syncChanges` answers in its place.
    var routes: [String: (HTTPResponse.Status, String)] {
        get throws {
            var routes: [String: (HTTPResponse.Status, String)] = [:]
            for answer in try answers where answer.file.hasSuffix(".json") && answer.status < 400 {
                let path = String(answer.path.dropFirst("/api/v2".count).prefix { $0 != "?" })
                routes["\(answer.method) \(path)"] = (.init(code: answer.status), try text(answer.file))
            }
            return routes
        }
    }

    /// getSyncChanges' answers: a diff to a replica that has a version, else the first page.
    func syncChanges(_ sent: RoutingTransport.Sent) throws -> (HTTPResponse.Status, String)? {
        guard sent.path == "/sync/changes" else { return nil }
        return (
            .ok, try text(sent.query.contains("afterVersion=") ? "getSyncChanges-diff.json" : "getSyncChanges.json")
        )
    }

    /// The account Me's device signed in as, the household's adult, read apart from the kit's decoding.
    var adult: UID {
        get throws {
            let me = try JSONSerialization.jsonObject(with: Data(text("getMe.json").utf8)) as? [String: Any]
            return try XCTUnwrap(((me?["account"] as? [String: Any])?["id"] as? String).flatMap(UID.init))
        }
    }
}

/// Each recorded set reads through the kit's own client and replica code, and a launch against it reaches Home.
@MainActor
final class ContractFixtureTests: XCTestCase {
    private let server = URL(string: "https://media.example.test:8477")!
    private var fixtures: [ReplicaFixture] = []

    override func tearDown() {
        for fixture in fixtures { fixture.remove() }
        fixtures = []
    }

    private func fixture() -> ReplicaFixture {
        let fixture = ReplicaFixture()
        fixtures.append(fixture)
        return fixture
    }

    /// Every answer recorded for an operation this build calls decodes as the generated client reads it.
    func testEveryAnswerOfAnOperationTheAppsCallDecodes() async throws {
        for set in ContractSet.allCases {
            let transport = SyncTransport()
            transport.routes.routes = try set.routes
            transport.routes.respond = { try? set.syncChanges($0) }
            transport.snapshot = set.directory.appending(path: "snapshot.sqlite")
            let client = ServerEndpoint(baseURL: server).client(token: "t", transport: transport)
            let adult = try set.adult
            let name = set.rawValue

            let health = try await client.getHealth().ok.body.json
            XCTAssertFalse(health.version.isEmpty, name)
            let me = try await client.getMe().ok.body.json
            XCTAssertFalse(me.profiles.isEmpty, name)
            _ = try await client.setProfilePreferences(path: .init(profileId: adult), body: .json(.init())).ok.body
                .json
            let home = try await client.getHome(
                path: .init(profileId: adult), query: .init(date: OccasionsModel.day(Date(), in: .current))
            ).ok.body.json
            XCTAssertFalse(home.rows.isEmpty, name)
            let snapshot = CapabilitySnapshotBuilder.snapshot(
                FakeCapabilities().current, server: ServerEndpoint(baseURL: server), maxBitrate: nil)
            let stream = try await client.startPlayback(
                body: .json(.init(profileId: adult, itemId: adult, snapshot: snapshot))
            ).created.body.json
            XCTAssertFalse(stream.streamUrl.isEmpty, name)
            let first = try await client.getSyncChanges(query: .init(schema: 1)).ok.body.json
            XCTAssertEqual(first.mode, .snapshot, name)
            let diff = try await client.getSyncChanges(query: .init(schema: 1, afterVersion: 42)).ok.body.json
            XCTAssertEqual(diff.mode, .diff, name)
            let file = try await Data(
                collecting: client.getSyncSnapshot(query: .init(schema: 1)).ok.body.applicationVnd_sqlite3,
                upTo: 1 << 24)
            XCTAssertFalse(file.isEmpty, name)

            transport.routes.routes["GET /me"] = (.unauthorized, try set.text("getMe-401.json"))
            do {
                _ = try await client.getMe().ok
                XCTFail("\(name): a 401 throws")
            } catch {
                XCTAssertEqual(APIError.from(error)?.code, .unauthorized, name)
            }
        }
    }

    /// A launch the set answers opens on the remembered profile's Home, with its replica from the set's snapshot.
    func testALaunchAgainstEachSetReachesHome() async throws {
        for set in ContractSet.allCases {
            let name = set.rawValue
            let fixture = fixture()
            let transport = SyncTransport()
            transport.routes.routes = try set.routes
            transport.routes.routes["POST /me/lock"] = (.noContent, "")
            transport.routes.respond = { try? set.syncChanges($0) }
            transport.snapshot = set.directory.appending(path: "snapshot.sqlite")
            let store = MemoryCredentialStore()
            store.server = server
            store.token = "t"
            let adult = try set.adult
            store.profileMemories["\(ServerEndpoint(baseURL: server).baseURL.absoluteString) \(adult)"] =
                ProfileMemory(remember: true, skipPin: true, lastProfileId: adult)
            let model = AppModel(
                store: store, deviceName: "Mac", transport: transport, replicaDirectory: fixture.directory)

            await model.restore()

            XCTAssertEqual(model.phase, .browsing, name)
            XCTAssertEqual(store.token, "t", name)
            let sync = try XCTUnwrap(model.sync, name)
            try await sync.engine.catchUp()
            XCTAssertFalse(sync.replica.isEmpty, "\(name): the snapshot is adopted")
            let client = try XCTUnwrap(model.client, name)
            let endpoint = try XCTUnwrap(model.endpoint, name)
            let catalog = CatalogModel(client: client, replica: sync.replica, queue: sync.queue, profileId: adult)
            let home = HomeModel()
            let loaded = await home.load(catalog, server: endpoint)
            XCTAssertTrue(loaded, name)
            XCTAssertFalse(home.rows.isEmpty, name)
            await model.signOut(flush: false)
        }
    }

    /// Each set's snapshot is adopted, kept by the next launch's check, and read by Home and the catalog.
    func testEachSetsSnapshotIsAdoptedKeptAndRead() async throws {
        for set in ContractSet.allCases {
            let name = set.rawValue
            let fixture = fixture()
            try FileManager.default.createDirectory(at: fixture.downloads, withIntermediateDirectories: true)
            let file = fixture.downloads.appending(path: "\(UUID().uuidString).part")
            try FileManager.default.copyItem(at: set.directory.appending(path: "snapshot.sqlite"), to: file)
            try fixture.open().adopt(file, prepare: ReplicaSearch.build)

            let relaunched = try fixture.open()
            XCTAssertFalse(relaunched.dropOutdated(), name)
            XCTAssertFalse(relaunched.isEmpty, name)
            let adult = try set.adult
            let (items, rows) = try await relaunched.read { db in
                let items = try ReplicaRows.items(
                    db, "i.id \(ReplicaRows.browsedBy) ORDER BY \(ReplicaRows.titleOrder)", [adult], for: adult)
                return (items, try HomeRowSetting.read(db, profiles: [adult])[adult] ?? [])
            }
            XCTAssertFalse(items.isEmpty, name)
            XCTAssertFalse(rows.isEmpty, name)
        }
    }
}
