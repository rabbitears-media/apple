import Foundation
import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A device against a real server of any release from ActionQueue.replayVersion on: its first sync, the lists
/// every tab reads, changes it queues reaching the server, and the server's own changes reaching it after.
/// Without RE_COMPAT_SERVER_URL, RE_COMPAT_USER and RE_COMPAT_PASSWORD it skips; the server needs two
/// movies, a show, music and a YouTube channel. What it changes on the server it sets back.
@MainActor
final class ServerCompatLiveTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
    }

    /// A new device's token, and its active profile.
    private func signIn(_ url: URL, _ email: String, _ password: String) async throws -> (String, UID) {
        let signed = try await Client.connect(to: url, token: nil).signIn(
            body: .json(.init(email: email, password: password, deviceName: "compat live", platform: .macos))
        ).created.body.json
        return (signed.token, signed.me.activeProfileId)
    }

    func testAFirstSyncReadsEveryTabAndQueuedChangesAndTheServersOwnBothArrive() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["RE_COMPAT_SERVER_URL"], let url = URL(string: address),
            let email = environment["RE_COMPAT_USER"], let password = environment["RE_COMPAT_PASSWORD"]
        else { throw XCTSkip("RE_COMPAT_SERVER_URL, RE_COMPAT_USER and RE_COMPAT_PASSWORD are not set") }
        let (token, profile) = try await signIn(url, email, password)
        // Another device of the household: the server's truth, and its own changes.
        let rest = Client.connect(to: url, token: try await signIn(url, email, password).0)
        let directory = FileManager.default.temporaryDirectory.appending(path: "compat-live-\(UUID())")
        directories.append(directory)
        let device = try SyncDevice(server: url, token: token, directory: directory)

        try await device.engine.catchUp()
        let ranges = device.engine.ranges.map {
            "api \($0.apiMin)–\($0.apiMax), schema \($0.schemaMin)–\($0.schemaMax)"
        }
        print("compat-live: server \(ranges ?? "no ranges"); sync requests \(device.sent.paths())")
        XCTAssertFalse(device.engine.unsupported)
        XCTAssertFalse(device.engine.serverBehind)
        try await readsEveryTab(device.replica, profile)

        let movies = try await Served.items(rest, .movie).map(\.id)
        XCTAssertGreaterThan(movies.count, 1)
        let (watchedOne, starredOne) = (movies[0], movies[1])
        let watched = try await isWatched(rest, profile, watchedOne)
        let starred = try await favorites(rest, profile).contains(starredOne)
        let autoplay = try await rest.getProfile(path: .init(profileId: profile)).ok.body.json.autoplay ?? true
        addTeardownBlock {
            _ = try? await rest.putWatchState(
                path: .init(profileId: profile, itemId: watchedOne), body: .json(.init(watched: watched)))
            if !starred {
                _ = try? await rest.deleteFavorite(path: .init(profileId: profile, itemId: starredOne))
            }
            _ = try? await rest.setProfilePreferences(
                path: .init(profileId: profile), body: .json(.init(autoplay: autoplay)))
        }

        try await device.queue.putWatchState(!watched, item: watchedOne, as: profile)
        if !starred { try await device.queue.putFavorite(item: starredOne, as: profile) }
        try await device.queue.setProfilePreferences(
            profile, color: nil, hideKidsContent: nil, autoplay: !autoplay, as: profile)
        let flushed = await device.queue.flush()
        let queued = try await device.queued()
        print("compat-live: flush \(flushed), left queued \(queued ?? -1), notices \(device.notices.all)")
        XCTAssertEqual(flushed, .done)
        XCTAssertEqual(queued, 0)
        XCTAssertEqual(device.notices.all, [], "none rejected")
        let servedWatched = try await isWatched(rest, profile, watchedOne)
        XCTAssertEqual(servedWatched, !watched, "the watched mark")
        let servedFavorites = try await favorites(rest, profile)
        XCTAssertTrue(servedFavorites.contains(starredOne), "the favorite")
        let servedAutoplay = try await rest.getProfile(path: .init(profileId: profile)).ok.body.json.autoplay
        XCTAssertEqual(servedAutoplay, !autoplay, "the preference")

        _ = try await rest.putWatchState(
            path: .init(profileId: profile, itemId: watchedOne), body: .json(.init(watched: watched))
        ).ok
        try await device.engine.catchUp()
        let held = try await device.replica.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT watched FROM watch_state WHERE account_id = ? AND item_id = ?",
                arguments: [profile, watchedOne])
        }
        XCTAssertEqual(held, watched, "the server's own change reaches the replica")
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
                "search": try CatalogModel.search("", MusicRows.Filter.all, profile, db).movies.count,
            ]
        }
        print("compat-live: rows \(tabs.sorted { $0.key < $1.key })")
        for tab in ["movies", "tv", "music", "youtube"] { XCTAssertGreaterThan(tabs[tab] ?? 0, 0, tab) }
    }

    private func isWatched(_ rest: Client, _ profile: UID, _ item: UID) async throws -> Bool {
        try await Served.watchStates(rest, profile).first { $0.itemId == item }?.watched ?? false
    }

    private func favorites(_ rest: Client, _ profile: UID) async throws -> [UID] {
        try await rest.listFavorites(path: .init(profileId: profile)).ok.body.json.items.map(\.itemId)
    }
}
