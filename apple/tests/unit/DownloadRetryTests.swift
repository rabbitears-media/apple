import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A pump or sync that meets a server it cannot reach, or a proxy, keeps every download and tries again.
extension DownloadStoreTests {
    func testAPumpTheServerStoppedTriesAgainByItself() async throws {
        harness.downloader.failure = .interrupted(resumeData: nil)
        harness.resolves["item/\(UID.n(20))"] = [Fixtures.downloadTitle(20, "movie")]
        try await harness.download(.title(20))
        XCTAssertEqual(store.titles[20]?.state, .pending)
        harness.downloader.failure = nil
        for _ in 0..<500 where store.titles[20]?.state != .onDevice {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(store.titles[20]?.state, .onDevice)
    }

    /// A proxy in front of the server may answer 404 with a body of its own.
    func testA404TheServerDidNotSendKeepsTheProfilesRequestsAndDownloads() async throws {
        let proxied: (HTTPResponse.Status, String) = (.notFound, "<html>404 Not Found</html>")
        harness.resolves["item/\(UID.n(10))"] = [Fixtures.downloadTitle(101, "episode")]
        try await harness.download(.show(10))
        let answer = harness.transport.respond
        for path in ["/profiles/\(UID.n(1))/downloads/resolve", "/profiles/\(UID.n(1))/downloads/sync"] {
            harness.transport.respond = { $0.path == path ? proxied : answer?($0) }
            await store.sync(profile: 1)
            XCTAssertEqual(store.requests(for: 1).map(\.target), [.show(10)], path)
            XCTAssertTrue(harness.exists(101), path)
        }
    }
}

/// A sync asks the server again only for what can have changed or a retry can fix.
extension DownloadStoreTests {
    /// Standing requests resolve with the replica's library and the profile's settings, so a sync that finds
    /// neither changed since the last one asks the server nothing again.
    func testASyncResolvesAgainOnlyOnceTheReplicaOrTheProfilesSettingsMove() async throws {
        harness.resolves["item/\(UID.n(10))"] = [Fixtures.downloadTitle(101, "episode")]
        try await harness.download(.show(10))
        let resolves = { self.harness.transport.paths(.post).filter { $0.hasSuffix("/downloads/resolve") }.count }
        await store.sync(profile: 1)
        let once = resolves()
        await store.sync(profile: 1)
        XCTAssertEqual(resolves(), once)

        harness.resolves["item/\(UID.n(10))"] = [
            Fixtures.downloadTitle(101, "episode"), Fixtures.downloadTitle(102, "episode"),
        ]
        try await harness.replica.seed { try $0.execute(sql: "UPDATE sync_state SET version = version + 1") }
        await store.sync(profile: 1)
        XCTAssertEqual(resolves(), once + 1)
        XCTAssertEqual(store.request(.show(10), profile: 1)?.titles, [101, 102])

        harness.resolves["item/\(UID.n(10))"] = [
            Fixtures.downloadTitle(101, "episode"), Fixtures.downloadTitle(102, "episode"),
            Fixtures.downloadTitle(103, "episode", watched: true),
        ]
        var settings = store.settings(1)
        settings.keep[1] = false
        store.setSettings(settings, for: 1)
        await store.sync(profile: 1)
        XCTAssertEqual(store.request(.show(10), profile: 1)?.titles, [101, 102])
        settings.keep[1] = true
        store.setSettings(settings, for: 1)
        await store.sync(profile: 1)
        XCTAssertEqual(
            store.request(.show(10), profile: 1)?.titles, [101, 102, 103], "a library keeping watched titles again")
    }

    func testASyncClaimsAgainWhatFailedButNotWhatTheServerRefusesForGood() async throws {
        harness.refusing = [2: Fixtures.error("conflict", "no file"), 3: Fixtures.error("bad_request", "Not a title")]
        harness.resolves["item/\(UID.n(50))"] = (1...3).map { Fixtures.downloadTitle(UID.n($0), "song") }
        try await harness.download(.album(50))
        harness.refusing = [:]
        await store.sync(profile: 1)
        await harness.settle()
        XCTAssertEqual(store.titles[2]?.state, .failed("Nothing this device can keep"))
        XCTAssertEqual(store.titles[3]?.state, .onDevice)
    }
}
