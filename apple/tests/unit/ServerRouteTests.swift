import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A handshake that presents a set key per host and port, and a Bonjour that finds set servers.
final class FakeNetwork: @unchecked Sendable {
    private let lock = NSLock()
    private var keyTable: [String: String] = [:]
    private var foundServers: [FoundServer] = []
    private var browseCount = 0
    /// How long each browse takes before it gives what it found.
    var browseDelay = Duration.zero

    var keys: [String: String] {
        get { lock.withLock { keyTable } }
        set { lock.withLock { keyTable = newValue } }
    }
    var found: [FoundServer] {
        get { lock.withLock { foundServers } }
        set { lock.withLock { foundServers = newValue } }
    }
    var browses: Int { lock.withLock { browseCount } }

    var network: LocalNetwork {
        LocalNetwork(
            presentedKey: { host, port in
                guard let key = self.keys["\(host):\(port)"] else { throw URLError(.secureConnectionFailed) }
                return key
            },
            browse: {
                let (found, delay) = self.lock.withLock {
                    self.browseCount += 1
                    return (self.foundServers, self.browseDelay)
                }
                try? await Task.sleep(for: delay)
                return AsyncStream { continuation in
                    for server in found { continuation.yield(server) }
                    continuation.finish()
                }
            })
    }
}

enum KeyFixture {
    static let serverId = UID.n(77)
    static let pin = TLSFixture.p384.pin
    static let otherPin = TLSFixture.rsa2048.pin

    static func health(_ id: UID?) -> String {
        #"{"status":"ok","version":"1.0.0","setupRequired":false,"passwordReset":false"#
            + (id.map { #","serverId":"\#($0)""# } ?? "") + "}"
    }

    static func me(pin: String = pin, id: UID = serverId) -> String {
        String(Fixtures.me.dropLast())
            + #","serverKey":{"serverId":"\#(id)","spkiSha256":"\#(pin)","certificate":"PEM"}}"#
    }

    static func signedIn(pin: String = pin) -> String { #"{"token":"tok-1","me":\#(me(pin: pin))}"# }

    static func found(_ host: String, id: UID?) -> FoundServer {
        FoundServer(name: host, endpoint: ServerEndpoint(baseURL: URL(string: "http://\(host):8477")!), id: id)
    }
}

@MainActor
final class ServerCheckOrderTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var network: FakeNetwork!
    var model: AppModel!

    override func setUp() async throws {
        store = MemoryCredentialStore()
        network = FakeNetwork()
        transport = RoutingTransport([
            "GET /health": (.ok, KeyFixture.health(KeyFixture.serverId)),
            "POST /auth/sign-in": (.created, KeyFixture.signedIn()),
            "POST /auth/sign-out": (.noContent, ""),
            "GET /me": (.ok, KeyFixture.me()),
        ])
        // Public https at the default port presents no valid certificate, as at a LAN address.
        transport.hold = { sent in
            if sent.baseURL.scheme == "https", sent.baseURL.port == nil { throw URLError(.serverCertificateUntrusted) }
        }
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, network: network.network,
            replicaDirectory: Fixtures.replicas)
    }

    var asked: [String] { transport.sent.map { "\($0.method.rawValue) \($0.baseURL.absoluteString)\($0.path)" } }

    func testAServerThatAnswersTLSIsPinnedOnFirstUseAndSignedInOverIt() async throws {
        network.keys["192.168.1.20:8477"] = KeyFixture.pin
        let plain = try XCTUnwrap(URL(string: "http://192.168.1.20:8477"))
        store.insecureServers = [plain]
        let server = try await model.check("192.168.1.20")
        XCTAssertEqual(server.baseURL, plain)
        XCTAssertTrue(server.encrypted)
        XCTAssertFalse(model.needsOptIn(server))
        XCTAssertEqual(server.route.pin, KeyFixture.pin)
        XCTAssertEqual(server.route.serverId, KeyFixture.serverId)
        XCTAssertEqual(
            ServerTrust.shared.decide(host: "192.168.1.20", port: 8477, spkiSha256: KeyFixture.pin), .trust)
        XCTAssertEqual(
            asked, ["GET https://192.168.1.20/api/v2/health", "GET https://192.168.1.20:8477/api/v2/health"])

        let field = ServerCheck()
        field.text = "192.168.1.20"
        await field.run(with: model)
        XCTAssertEqual(field.state, .found(server))

        try await model.signIn(server: "192.168.1.20", email: "a@example.test", password: "x")
        XCTAssertTrue(asked.contains("POST https://192.168.1.20:8477/api/v2/auth/sign-in"))
        XCTAssertEqual(store.server, plain)
        XCTAssertEqual(store.token, "tok-1")
        XCTAssertEqual(
            store.serverKey, ServerPin(serverId: KeyFixture.serverId, spkiSha256: KeyFixture.pin, address: plain))
        XCTAssertEqual(store.insecureServers, [])
        XCTAssertTrue(model.serverEncrypted)
        XCTAssertFalse(asked.contains { $0.hasPrefix("GET http://") || $0.hasPrefix("POST http://") })
    }

    func testASignInWhoseMeNamesAnotherKeyIsRefusedAndKeepsNothing() async throws {
        network.keys["192.168.1.20:8477"] = KeyFixture.pin
        transport.routes["POST /auth/sign-in"] = (.created, KeyFixture.signedIn(pin: KeyFixture.otherPin))
        do {
            try await model.signIn(server: "192.168.1.20", email: "a@example.test", password: "x")
            XCTFail("signed in")
        } catch {
            XCTAssertEqual(error as? AppError, .keyChanged("192.168.1.20"))
        }
        XCTAssertNil(store.server)
        XCTAssertNil(store.token)
        XCTAssertNil(store.serverKey)
        XCTAssertEqual(asked.last, "POST https://192.168.1.20:8477/api/v2/auth/sign-out")
    }

    func testPlainHTTPIsAskedOnlyWhenTheHandshakeFails() async throws {
        let server = try await model.check("192.168.1.20")
        XCTAssertFalse(server.encrypted)
        XCTAssertTrue(model.needsOptIn(server))
        XCTAssertEqual(asked.last, "GET http://192.168.1.20:8477/api/v2/health")

        network.keys["192.168.1.21:8477"] = KeyFixture.pin
        transport.hold = { sent in
            if sent.baseURL.scheme == "https" {
                throw URLError(sent.baseURL.port == nil ? .cannotConnectToHost : .timedOut)
            }
        }
        do {
            _ = try await model.check("192.168.1.21")
            XCTFail("checked")
        } catch {
            XCTAssertEqual(error as? AppError, .notAnswering("192.168.1.21"))
        }
        XCTAssertFalse(asked.contains("GET http://192.168.1.21:8477/api/v2/health"))
    }
}

@MainActor
final class ServerKeyUpgradeTests: XCTestCase {
    func testAStoredPlainHTTPSessionMovesToTLSOnItsFirstKeyedMe() async throws {
        let plain = try XCTUnwrap(URL(string: "http://nas.local:8477"))
        let store = MemoryCredentialStore()
        store.server = plain
        store.token = "tok-1"
        store.insecureServers = [plain]
        let transport = RoutingTransport(["GET /me": (.ok, KeyFixture.me())])
        let model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
        XCTAssertFalse(model.serverEncrypted)
        await model.restore()
        XCTAssertEqual(store.token, "tok-1")
        XCTAssertEqual(
            store.serverKey, ServerPin(serverId: KeyFixture.serverId, spkiSha256: KeyFixture.pin, address: plain))
        XCTAssertEqual(store.insecureServers, [])
        XCTAssertTrue(model.serverEncrypted)
        XCTAssertEqual(ServerTrust.shared.decide(host: "nas.local", port: 8477, spkiSha256: KeyFixture.pin), .trust)
        let before = transport.sent.count
        await model.reload()
        let after = transport.sent.dropFirst(before).filter { $0.path == "/me" }
        XCTAssertEqual(after.map(\.baseURL.absoluteString), ["https://nas.local:8477/api/v2"])
        // Media stays plain http at the same host and port.
        XCTAssertEqual(
            model.endpoint?.resolveStream("/api/v2/streams/k/main.m3u8").absoluteString,
            "http://nas.local:8477/api/v2/streams/k/main.m3u8")
    }

    func testAStoredSessionWithoutAKeyKeepsItsTokenAndKeysLoadFromDefaults() throws {
        let suite = "server-key-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try XCTUnwrap(URL(string: "http://nas.local:8477"))
        // As an older build left it: the server, no key.
        defaults.set(server, forKey: "server")
        XCTAssertEqual(KeychainCredentialStore(defaults: defaults).server, server)
        XCTAssertNil(KeychainCredentialStore(defaults: defaults).serverKey)
        let key = ServerPin(serverId: KeyFixture.serverId, spkiSha256: KeyFixture.pin, address: server)
        KeychainCredentialStore(defaults: defaults).serverKey = key
        XCTAssertEqual(KeychainCredentialStore(defaults: defaults).serverKey, key)
        KeychainCredentialStore(defaults: defaults).serverKey = nil
        XCTAssertNil(KeychainCredentialStore(defaults: defaults).serverKey)
    }

    func testARestoredSessionIsReachedAtItsKeptHintAndKeepsANewOne() async throws {
        let signedInAt = try XCTUnwrap(URL(string: "http://192.168.1.20:8477"))
        let store = MemoryCredentialStore()
        store.server = signedInAt
        store.token = "tok-1"
        store.serverKey = ServerPin(
            serverId: KeyFixture.serverId, spkiSha256: KeyFixture.pin, address: URL(string: "http://192.168.1.30:8477")!
        )
        let network = FakeNetwork()
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        let transport = RoutingTransport(["GET /me": (.ok, KeyFixture.me())])
        transport.respond = { sent in
            sent.path == "/health" ? (.ok, KeyFixture.health(KeyFixture.serverId)) : nil
        }
        let model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, network: network.network,
            replicaDirectory: Fixtures.replicas)
        await model.restore()
        XCTAssertEqual(transport.sent.first { $0.path == "/me" }?.baseURL.host(), "192.168.1.30")
        transport.hold = { if $0.baseURL.host() == "192.168.1.30" { throw URLError(.cannotConnectToHost) } }
        await model.reload()
        for _ in 0..<100 where store.serverKey?.address.host() != "192.168.1.40" { await Task.yield() }
        XCTAssertEqual(store.serverKey?.address.absoluteString, "http://192.168.1.40:8477")
        // The identity stays the address signed in at.
        XCTAssertEqual(store.server, signedInAt)
        XCTAssertEqual(model.endpoint?.baseURL, signedInAt)
    }
}
