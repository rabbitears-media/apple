import Foundation
import GRDB
import OpenAPIRuntime
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A device against a real server of any release this build should work
/// with: its first sync and the lists every tab reads, and a queued write.
/// Without RE_COMPAT_SERVER_URL, RE_COMPAT_USER and RE_COMPAT_PASSWORD it
/// skips; the server needs a movie, a show, music and a YouTube channel.
@MainActor
final class ServerCompatLiveTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
    }

    private struct Signed {
        let url: URL
        let token: String
        let profile: UID
        let device: SyncDevice
    }

    private func signedIn() async throws -> Signed {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["RE_COMPAT_SERVER_URL"], let url = URL(string: address),
            let email = environment["RE_COMPAT_USER"], let password = environment["RE_COMPAT_PASSWORD"]
        else { throw XCTSkip("RE_COMPAT_SERVER_URL, RE_COMPAT_USER and RE_COMPAT_PASSWORD are not set") }
        let signed = try await Client.connect(to: url, token: nil).signIn(
            body: .json(.init(email: email, password: password, deviceName: "compat live", platform: .macos))
        ).created.body.json
        let directory = FileManager.default.temporaryDirectory.appending(path: "compat-live-\(UUID())")
        directories.append(directory)
        let device = try SyncDevice(server: url, token: signed.token, directory: directory)
        return Signed(url: url, token: signed.token, profile: signed.me.activeProfileId, device: device)
    }

    /// The rows of the TV, Movies, Music and YouTube tabs and of search, each tab having some.
    private func readsEveryTab(_ replica: Replica, _ profile: UID) async throws {
        let tabs = try await replica.read { db -> [String: Int] in
            var all = MusicRows.Filter()
            all.limit = MusicRows.Filter.all
            let items = try ReplicaRows.items(db, "i.id \(ReplicaRows.browsedBy)", [profile], for: profile)
            return [
                "movies": items.count { $0.kind == .movie },
                "tv": items.count { $0.kind == .show },
                "music": try MusicRows.artists(db, profile, all).0.count,
                "youtube": try YouTubeRows.channels(db, profile).count,
                "search": try ReplicaSearch.items(matching: "", in: db).count,
            ]
        }
        print("compat-live: rows \(tabs.sorted { $0.key < $1.key })")
        for tab in ["movies", "tv", "music", "youtube"] { XCTAssertGreaterThan(tabs[tab] ?? 0, 0, tab) }
    }

    func testAFirstSyncReadsEveryTab() async throws {
        let signed = try await signedIn()
        let (profile, device) = (signed.profile, signed.device)
        try await device.engine.catchUp()
        let ranges = device.engine.ranges.map {
            "api \($0.apiMin)–\($0.apiMax), schema \($0.schemaMin)–\($0.schemaMax)"
        }
        print("compat-live: server \(ranges ?? "no ranges"); unsupported \(device.engine.unsupported)")
        print("compat-live: sync requests \(device.sent.paths())")
        XCTAssertFalse(device.engine.unsupported)
        try await readsEveryTab(device.replica, profile)
    }

    /// On a replica of the server's own snapshot, as a device synced before keeps.
    func testASnapshotOfTheServerReadsEveryTabAndAQueuedWriteIsDeliveredOrKept() async throws {
        let signed = try await signedIn()
        let (profile, device) = (signed.profile, signed.device)
        let rest = Client.connect(to: signed.url, token: signed.token)
        let body = try await rest.getSyncSnapshot(query: .init(schema: 1)).ok.body.applicationVnd_sqlite3
        let file = device.replica.partFile()
        try await Data(collecting: body, upTo: 256 << 20).write(to: file)
        try device.replica.adopt(file, prepare: ReplicaSearch.build)
        XCTAssertFalse(device.replica.dropOutdated())
        try await readsEveryTab(device.replica, profile)

        let movies = try await Served.items(rest, .movie)
        let movie = try XCTUnwrap(movies.first?.id)
        let before = try await Served.watchStates(rest, profile).first { $0.itemId == movie }?.watched ?? false
        try await device.queue.putWatchState(!before, item: movie, as: profile)
        let shown = try await device.replica.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT watched FROM watch_state WHERE account_id = ? AND item_id = ?",
                arguments: [profile, movie])
        }
        let flushed = await device.queue.flush()
        let again = await device.queue.flush()
        let queued = try await device.queued() ?? -1
        let served = try await Served.watchStates(rest, profile).first { $0.itemId == movie }?.watched ?? false
        print(
            "compat-live: watched \(!before) write shown at once \(shown == !before), flush \(flushed) then \(again),"
                + " left queued \(queued), server has it \(served == !before), notices \(device.notices.all)")
        XCTAssertTrue(served == !before || queued > 0, "the write reached the server or is kept to send again")
    }
}
