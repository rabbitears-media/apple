import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class RediscoveryTests: XCTestCase {
    var transport: RoutingTransport!
    var network: FakeNetwork!
    private let changes = Changes()

    final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [ServerRoute.Change] = []
        var all: [ServerRoute.Change] { lock.withLock { list } }
        func add(_ change: ServerRoute.Change) { lock.withLock { list.append(change) } }
    }

    override func setUp() {
        network = FakeNetwork()
        transport = RoutingTransport(["GET /me": (.ok, KeyFixture.me())])
        transport.respond = { sent in
            guard sent.path == "/health" else { return nil }
            // .31 is another server that advertises no id.
            return (.ok, KeyFixture.health(sent.baseURL.host() == "192.168.1.31" ? UID.n(5) : KeyFixture.serverId))
        }
    }

    private func endpoint(_ address: String) -> ServerEndpoint {
        let endpoint = ServerEndpoint(baseURL: URL(string: address)!)
        endpoint.route.adopt(pin: KeyFixture.pin, serverId: KeyFixture.serverId)
        let changes = changes
        endpoint.route.use(network: network.network, transport: transport) { changes.add($0) }
        return endpoint
    }

    private func unreachable(_ host: String, _ code: URLError.Code = .cannotConnectToHost) {
        transport.hold = { if $0.baseURL.host() == host { throw URLError(code) } }
    }

    /// The public address answers every request itself, as a proxy with no server behind it does.
    private func publicAnswers(_ status: HTTPResponse.Status, _ type: String, _ body: String) {
        let server = transport.respond
        transport.respond = { sent in
            if sent.baseURL.host() == "media.example.com" { return (status, body) }
            return server?(sent)
        }
        transport.contentType = { $0.baseURL.host() == "media.example.com" ? type : nil }
    }

    /// Bonjour finds the server at .40, which answers the call the public address did not.
    private func assertServedLocally(file: StaticString = #filePath, line: UInt = #line) async throws {
        let server = endpoint("https://media.example.com")
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        _ = try await server.client(token: "t", transport: transport).getMe().ok
        XCTAssertEqual(changes.all, [.local(URL(string: "http://192.168.1.40:8477")!)], file: file, line: line)
        XCTAssertEqual(
            asked,
            [
                "https://media.example.com/api/v2/me", "https://media.example.com/api/v2/health",
                "https://192.168.1.40:8477/api/v2/health", "https://192.168.1.40:8477/api/v2/me",
            ], file: file, line: line)
    }

    private var asked: [String] { transport.sent.map { "\($0.baseURL.absoluteString)\($0.path)" } }

    func testAnUnreachableHintIsFoundAgainByIdAndReplacedOnTheLocalNetwork() async throws {
        let server = endpoint("http://192.168.1.20:8477")
        XCTAssertEqual(server.resolveStream("/s").absoluteString, "http://192.168.1.20:8477/s")
        unreachable("192.168.1.20")
        network.found = [
            KeyFixture.found("192.168.1.30", id: UID.n(4)), KeyFixture.found("192.168.1.31", id: nil),
            KeyFixture.found("192.168.1.40", id: KeyFixture.serverId),
        ]
        _ = try await server.client(token: "t", transport: transport).getMe().ok
        XCTAssertEqual(
            asked,
            [
                "https://192.168.1.20:8477/api/v2/me", "https://192.168.1.20:8477/api/v2/health",
                "https://192.168.1.31:8477/api/v2/health",
                "https://192.168.1.40:8477/api/v2/health", "https://192.168.1.40:8477/api/v2/me",
            ])
        XCTAssertEqual(changes.all, [.moved(URL(string: "http://192.168.1.40:8477")!)])
        XCTAssertEqual(server.route.apiBase.absoluteString, "https://192.168.1.40:8477")
        XCTAssertTrue(server.streamMoved)
        XCTAssertEqual(server.resolveStream("/s").absoluteString, "http://192.168.1.40:8477/s")
        XCTAssertFalse(server.streamMoved)
        XCTAssertEqual(server.baseURL.absoluteString, "http://192.168.1.20:8477")
    }

    /// Found where it was, a server that let a POST time out may have it; one that moved never had it.
    func testATimedOutPostIsSentAgainOnlyToAServerThatMoved() async throws {
        let client = endpoint("http://192.168.1.20:8477").client(token: "t", transport: transport)
        transport.routes["POST /me/lock"] = (.noContent, "")
        transport.hold = { if $0.path == "/me/lock" { throw URLError(.timedOut) } }
        network.found = [KeyFixture.found("192.168.1.20", id: KeyFixture.serverId)]
        _ = try? await client.lockDevice().noContent
        transport.hold = { if $0.baseURL.host() == "192.168.1.20" { throw URLError(.timedOut) } }
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        // The first session's proof of .20 stands for the rest period; this one has none.
        let moved = endpoint("http://192.168.1.20:8477").client(token: "t", transport: transport)
        _ = try await moved.lockDevice().noContent
        XCTAssertEqual(
            asked.filter { $0.hasSuffix("/me/lock") }.compactMap { URL(string: $0)?.host() },
            ["192.168.1.20", "192.168.1.20", "192.168.1.40"])
    }

    func testAnErrorAtAnAddressWhoseHealthProvesTheServerIsTheServersOwn() async {
        for (status, code) in [(HTTPResponse.Status.notFound, "not_found"), (.internalServerError, "internal")] {
            let server = endpoint("https://media.example.com")
            transport.routes["GET /me"] = (status, Fixtures.error(code, "from the server"))
            do {
                _ = try await server.client(token: "t", transport: transport).getMe().ok
                XCTFail("answered")
            } catch {
                XCTAssertEqual(APIError.from(error)?.status, status.code)
                XCTAssertEqual(APIError.from(error)?.message, "from the server")
            }
        }
        XCTAssertEqual(asked.filter { $0.hasSuffix("/health") }.count, 2)
        XCTAssertEqual(network.browses, 0)
        XCTAssertEqual(changes.all, [])
    }

    func testAPublicAddressAnsweringAProxysErrorPageIsLeftForTheServerOnTheLocalNetwork() async throws {
        publicAnswers(HTTPResponse.Status(code: 530), "text/plain", "error code: 1033")
        try await assertServedLocally()
    }

    func testAPublicAddressAnsweringAPageForJSONIsLeftForTheServerOnTheLocalNetwork() async throws {
        publicAnswers(.ok, "text/html; charset=utf-8", "<html>Sign in to this network</html>")
        try await assertServedLocally()
    }

    func testAPublicAddressWithAnUntrustedCertificateIsLeftForTheServerOnTheLocalNetwork() async throws {
        unreachable("media.example.com", .serverCertificateUntrusted)
        try await assertServedLocally()
    }

    func testAPublicAddressThatTimesOutIsLeftForTheServerOnTheLocalNetwork() async throws {
        unreachable("media.example.com", .timedOut)
        try await assertServedLocally()
    }

    /// Whatever answered a POST may have passed it on to the server, so it is not sent again where the server is found.
    func testAPostAProxyAnsweredIsNotSentAgainOnceTheServerIsFound() async throws {
        let client = endpoint("https://media.example.com").client(token: "t", transport: transport)
        transport.routes["POST /me/lock"] = (.noContent, "")
        publicAnswers(HTTPResponse.Status(code: 530), "text/plain", "error code: 1033")
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        do {
            _ = try await client.lockDevice().noContent
            XCTFail("answered")
        } catch {
            let inner = (error as? ClientError)?.underlyingError ?? error
            XCTAssertEqual((inner as? URLError)?.code, .cannotConnectToHost)
        }
        XCTAssertEqual(changes.all, [.local(URL(string: "http://192.168.1.40:8477")!)])
        _ = try await client.getMe().ok
        XCTAssertEqual(asked.filter { $0.hasSuffix("/me/lock") }, ["https://media.example.com/api/v2/me/lock"])
        XCTAssertEqual(asked.last, "https://192.168.1.40:8477/api/v2/me")
    }

    func testAPostThatCouldNotConnectIsSentAgainWhereTheServerIsFound() async throws {
        let client = endpoint("https://media.example.com").client(token: "t", transport: transport)
        transport.routes["POST /me/lock"] = (.noContent, "")
        unreachable("media.example.com")
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        _ = try await client.lockDevice().noContent
        XCTAssertEqual(
            asked.filter { $0.hasSuffix("/me/lock") },
            ["https://media.example.com/api/v2/me/lock", "https://192.168.1.40:8477/api/v2/me/lock"])
        XCTAssertEqual(changes.all, [.local(URL(string: "http://192.168.1.40:8477")!)])
    }

    func testACallerThatGaveUpAsksNoHealthAndLooksForNothing() async throws {
        let client = endpoint("https://media.example.com").client(token: "t", transport: transport)
        transport.hold = { _ in try await Task.sleep(for: .seconds(5)) }
        let call = Task { try await client.getMe().ok }
        for _ in 0..<500 where transport.sent.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        call.cancel()
        if case .success = await call.result { XCTFail("answered") }
        XCTAssertEqual(asked, ["https://media.example.com/api/v2/me"])
        XCTAssertEqual(network.browses, 0)
    }

    func testASecondFailureWithinTheRestPeriodAsksHealthOnce() async {
        let client = endpoint("https://media.example.com").client(token: "t", transport: transport)
        transport.routes["GET /me"] = (.internalServerError, Fixtures.error("internal"))
        _ = try? await client.getMe().ok
        _ = try? await client.getMe().ok
        XCTAssertEqual(asked.filter { $0.hasSuffix("/health") }, ["https://media.example.com/api/v2/health"])
        XCTAssertEqual(asked.filter { $0.hasSuffix("/me") }.count, 2)
    }

    func testAnotherKeyAtTheHintIsATriggerAndUnfoundReadsAsUntrusted() async {
        let server = endpoint("http://192.168.1.22:8477")
        transport.hold = { sent in
            if sent.baseURL.host() == "192.168.1.22" {
                // As the session's delegate refuses a key that is not the pin.
                _ = ServerTrust.shared.decide(host: "192.168.1.22", port: 8477, spkiSha256: KeyFixture.otherPin)
                throw URLError(.cancelled)
            }
        }
        do {
            _ = try await server.client(token: "t", transport: transport).getMe().ok
            XCTFail("answered")
        } catch {
            let inner = (error as? ClientError)?.underlyingError ?? error
            XCTAssertEqual((inner as? URLError)?.code, .serverCertificateUntrusted)
        }
        XCTAssertEqual(network.browses, 1)
    }

    func testRediscoveryNeverRunsTwiceAtOnceNorAgainRightAfterFindingNothing() async {
        let server = endpoint("http://192.168.1.23:8477")
        unreachable("192.168.1.23")
        network.browseDelay = .milliseconds(200)
        let client = server.client(token: "t", transport: transport)
        async let first = try? client.getMe().ok
        async let second = try? client.getMe().ok
        _ = await (first, second)
        XCTAssertEqual(network.browses, 1)
        _ = try? await client.getMe().ok
        XCTAssertEqual(network.browses, 1)
        XCTAssertEqual(changes.all, [])
    }

    func testAPublicServerIsReachedLocallyForNowThenGoesBackWhenItAnswers() async throws {
        let server = endpoint("https://media.example.com")
        unreachable("media.example.com")
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        _ = try await server.client(token: "t", transport: transport).getMe().ok
        XCTAssertEqual(changes.all, [.local(URL(string: "http://192.168.1.40:8477")!)])
        XCTAssertEqual(server.route.apiBase.absoluteString, "https://192.168.1.40:8477")
        XCTAssertTrue(server.encrypted)

        await server.route.recheckPublic()
        XCTAssertEqual(changes.all.count, 1)
        transport.hold = nil
        await server.route.recheckPublic()
        XCTAssertEqual(changes.all.last, .returned)
        XCTAssertEqual(server.route.apiBase.absoluteString, "https://media.example.com")
        XCTAssertEqual(asked.last, "https://media.example.com/api/v2/health")
    }

    func testARecheckAnsweredByAProxyStaysLocal() async throws {
        let server = endpoint("https://media.example.com")
        unreachable("media.example.com")
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        _ = try await server.client(token: "t", transport: transport).getMe().ok
        transport.hold = nil
        publicAnswers(HTTPResponse.Status(code: 530), "text/plain", "error code: 1033")
        await server.route.recheckPublic()
        XCTAssertEqual(asked.last, "https://media.example.com/api/v2/health")
        XCTAssertEqual(changes.all, [.local(URL(string: "http://192.168.1.40:8477")!)])
        XCTAssertEqual(server.route.apiBase.absoluteString, "https://192.168.1.40:8477")
    }
}
