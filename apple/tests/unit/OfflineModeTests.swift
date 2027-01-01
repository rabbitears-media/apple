import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// While the server cannot be reached: the Downloaded filter goes on by
/// itself, and what is certain to fail is disabled.
@MainActor
final class OfflineModeTests: XCTestCase {
    var harness: DownloadHarness!
    var store: DownloadStore { harness.store }

    override func setUp() async throws {
        harness = await DownloadHarness()
        harness.resolves["item/\(UID.n(20))"] = [Fixtures.downloadTitle(20, "movie")]
        try await harness.download(.title(20))
    }

    /// A call that finds no server, as any the apps make.
    private func goOffline() async {
        harness.goOffline()
        _ = try? await harness.client.getMe()
    }

    /// Signed in at the server's public address, with a title downloaded.
    private func atPublicAddress() async throws {
        harness = await DownloadHarness(endpoint: ServerEndpoint(baseURL: URL(string: "https://media.example.com")!))
        harness.resolves["item/\(UID.n(20))"] = [Fixtures.downloadTitle(20, "movie")]
        try await harness.download(.title(20))
    }

    /// The session knows the server's id and key, and Bonjour finds `lan`.
    private func keyed(lan: [FoundServer] = []) {
        let network = FakeNetwork()
        network.found = lan
        harness.endpoint.route.adopt(pin: KeyFixture.pin, serverId: KeyFixture.serverId)
        harness.endpoint.route.use(network: network.network, transport: harness.transport, changed: nil)
        harness.objects["GET /health"] = KeyFixture.health(KeyFixture.serverId)
    }

    /// The public address answers every call itself, as a dead tunnel's proxy does.
    private func proxyAtPublicAddress() {
        let server = harness.transport.respond
        let proxy = (HTTPResponse.Status(code: 530), "error code: 1033")
        harness.transport.respond = { sent in
            if sent.baseURL.host() == "media.example.com" { return proxy }
            return server?(sent)
        }
        harness.transport.contentType = { $0.baseURL.host() == "media.example.com" ? "text/plain" : nil }
    }

    func testAProxyInTheServersPlaceWithNoServerOnTheLocalNetworkIsOffline() async throws {
        try await atPublicAddress()
        keyed()
        proxyAtPublicAddress()
        do {
            _ = try await harness.client.getMe().ok
            XCTFail("answered")
        } catch {
            XCTAssertTrue(OfflineMiddleware.unreachable(error))
            XCTAssertEqual(AppError.from(error), .unreachable)
        }
        XCTAssertTrue(store.offline)
        XCTAssertTrue(store.downloadedOnly)
        XCTAssertEqual(ServerAction.allCases.filter { store.blocks($0, 30, profile: 1) }, ServerAction.allCases)
        XCTAssertFalse(store.blocks(.play, 20, profile: 1), "a downloaded title still plays")
    }

    func testAProxyInTheServersPlaceWithTheServerOnTheLocalNetworkIsOnline() async throws {
        try await atPublicAddress()
        await goOffline()
        XCTAssertTrue(store.offline)
        harness.transport.failure = nil
        keyed(lan: [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)])
        harness.objects["GET /me"] = Fixtures.me
        proxyAtPublicAddress()
        _ = try await harness.client.getMe().ok
        XCTAssertEqual(harness.transport.sent.last?.baseURL.absoluteString, "https://192.168.1.40:8477/api/v2")
        XCTAssertFalse(store.offline)
        XCTAssertFalse(store.downloadedOnly)
    }

    func testAnErrorHealthProvesIsTheServersAndLeavesItOnline() async throws {
        try await atPublicAddress()
        await goOffline()
        harness.transport.failure = nil
        keyed()
        harness.transport.routes["GET /me"] = (.internalServerError, Fixtures.error("internal"))
        do {
            _ = try await harness.client.getMe().ok
            XCTFail("answered")
        } catch {
            XCTAssertEqual(APIError.from(error)?.status, 500)
        }
        XCTAssertFalse(store.offline)
    }

    func testGoingOfflineSwitchesTheFilterOnOnceAndTheServersReturnOff() async {
        XCTAssertFalse(store.offline)
        await goOffline()
        XCTAssertTrue(store.offline)
        XCTAssertTrue(store.downloadedOnly)
        await goOffline()
        XCTAssertTrue(store.downloadedOnly, "a second unanswered call changes nothing")
        harness.goOnline()
        XCTAssertFalse(store.offline)
        XCTAssertFalse(store.downloadedOnly)
    }

    func testAFilterOnBeforeGoingOfflineStaysOnWhenTheServerReturns() async {
        store.downloadedOnly = true
        await goOffline()
        harness.goOnline()
        XCTAssertTrue(store.downloadedOnly)
    }

    func testAHandChangeWhileOfflineIsKeptWhenTheServerReturns() async {
        await goOffline()
        store.downloadedOnly = false
        harness.goOnline()
        XCTAssertFalse(store.downloadedOnly)

        await goOffline()
        XCTAssertTrue(store.downloadedOnly, "the next time offline switches it on again")
        store.downloadedOnly = false
        store.downloadedOnly = true
        harness.goOnline()
        XCTAssertTrue(store.downloadedOnly)
    }

    func testOfflineDisablesExactlyWhatNeedsTheServer() async {
        XCTAssertEqual(ServerAction.allCases, [.play, .download, .smartRules, .friends, .renameHousehold, .requests])
        XCTAssertEqual(ServerAction.allCases.filter { store.blocks($0, 30, profile: 1) }, [], "online, nothing")
        await goOffline()
        XCTAssertEqual(ServerAction.allCases.filter { store.blocks($0, 30, profile: 1) }, ServerAction.allCases)
        XCTAssertEqual(
            ServerAction.allCases.filter { store.blocks($0, 20, profile: 1) },
            [.download, .smartRules, .friends, .renameHousehold, .requests],
            "a downloaded title still plays")
        XCTAssertTrue(store.blocks(.play, 20, profile: 2), "only for the profile whose download it is")
    }

    // MARK: A launch

    /// The app's next launch on this device, Avery remembered and `downloads` its store.
    private func relaunch(_ downloads: DownloadStore?, serverKey: ServerPin? = nil) throws -> AppModel {
        try harness.keep(me: Fixtures.me)
        harness.objects["GET /me"] = Fixtures.me
        let credentials = MemoryCredentialStore()
        credentials.server = harness.endpoint.baseURL
        credentials.token = "tok-1"
        credentials.serverKey = serverKey
        credentials.profileMemories["\(harness.endpoint.baseURL.absoluteString) \(UID.n(1))"] =
            ProfileMemory(remember: true, skipPin: true, lastProfileId: 1)
        return AppModel(
            store: credentials, deviceName: "iPhone", transport: harness.transport, downloads: downloads,
            replicaDirectory: harness.fixture.directory)
    }

    /// What a launch reads of the downloads the last one kept.
    private func keptDownloads() -> DownloadStore {
        DownloadStore(directory: harness.directory, downloader: harness.downloader, facts: { DeviceFacts.decoder })
    }

    func testALaunchDimsWhatIsNotHereUntilTheServerAnswersAndDisablesNothing() async throws {
        let gate = Gate()
        defer { gate.open() }
        let downloads = keptDownloads()
        let app = try relaunch(downloads)
        harness.transport.hold = { _ in try await gate.wait() }
        let launch = Task { await app.restore() }
        try await until { app.phase == .browsing }

        XCTAssertTrue(app.dimmed(30))
        XCTAssertFalse(app.dimmed(20), "a downloaded title plays either way")
        XCTAssertFalse(downloads.offline)
        XCTAssertFalse(downloads.downloadedOnly)
        XCTAssertEqual(ServerAction.allCases.filter { app.needsServer($0, 30) }, [])

        gate.open()
        await launch.value
        XCTAssertFalse(app.dimmed(30))
    }

    func testALaunchWithNoServerStaysDimmedAndIsOffline() async throws {
        let downloads = keptDownloads()
        let app = try relaunch(downloads)
        harness.goOffline()
        await app.restore()
        XCTAssertEqual(app.phase, .browsing)
        XCTAssertTrue(app.dimmed(30))
        XCTAssertFalse(app.dimmed(20))
        XCTAssertTrue(downloads.offline)
        XCTAssertTrue(downloads.downloadedOnly)
        XCTAssertTrue(app.needsServer(.play, 30))
    }

    /// Me goes unanswered as the launch asks it, and nothing else asks the server but sync.
    func testSyncReachingTheServerAloneEndsOffline() async throws {
        let downloads = keptDownloads()
        let app = try relaunch(downloads)
        harness.goOffline()
        await app.restore()
        harness.objects["GET /sync/changes"] = SyncFixture.diff(version: 1)
        harness.transport.failure = nil
        let engine = try XCTUnwrap(app.sync).engine
        // The launch's own pass, which a call joins, may be one that failed.
        try await until { (try? await engine.catchUp()) != nil }
        XCTAssertFalse(app.dimmed(30))
        XCTAssertFalse(downloads.offline)
        XCTAssertFalse(downloads.downloadedOnly)
    }

    func testAServerAnsweringALaunchWithErrorsAloneIsReached() async throws {
        let app = try relaunch(
            keptDownloads(),
            serverKey: ServerPin(
                serverId: KeyFixture.serverId, spkiSha256: KeyFixture.pin, address: harness.endpoint.baseURL))
        harness.transport.respond = { sent in
            sent.path == "/health"
                ? (.ok, KeyFixture.health(KeyFixture.serverId)) : (.internalServerError, Fixtures.error("internal"))
        }
        await app.restore()
        XCTAssertEqual(app.phase, .browsing)
        XCTAssertFalse(app.dimmed(30))
    }

    func testWhereNothingDownloadsNothingDims() async throws {
        let app = try relaunch(nil)
        harness.goOffline()
        await app.restore()
        XCTAssertEqual(app.phase, .browsing)
        XCTAssertFalse(app.dimmed(30))
    }
}
