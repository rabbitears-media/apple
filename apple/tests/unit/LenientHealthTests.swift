import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A Health with a field that does not read still signs in and still proves its server, unless it is
/// the version, which is what makes the answer a server's.
@MainActor
final class LenientHealthTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var model: AppModel!

    override func setUp() async throws {
        ErrorReports.recent.withLock { $0 = [] }
        store = MemoryCredentialStore()
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
        ])
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
    }

    /// Health with `fields` after its four required ones, each given as `"key":value`.
    private static func health(
        status: String = #""ok""#, version: String = #""1.0.0""#, setupRequired: String = "false",
        passwordReset: String = "false", _ fields: String...
    ) -> String {
        let required =
            #""status":\#(status),"version":\#(version),"setupRequired":\#(setupRequired)"#
            + #","passwordReset":\#(passwordReset)"#
        return "{" + ([required] + fields).joined(separator: ",") + "}"
    }

    /// Each session's reporter takes a message once, whatever number of Health reads met it.
    private func assertReported(file: StaticString = #filePath, line: UInt = #line) {
        let reports = ErrorReports.recent.withLock { $0 }.filter { $0.context == "getHealth" }
        XCTAssertFalse(reports.isEmpty, file: file, line: line)
        XCTAssertTrue(
            reports.allSatisfy { $0.detail == "Health read without what did not read" }, file: file, line: line)
    }

    func testAHealthWithAnOptionalFieldThatDoesNotReadStillSignsInAndKeepsTheRest() async throws {
        transport.routes["GET /health"] = (
            .ok, Self.health(#""serverName":"The Den""#, #""timeZone":5"#, #""publicUrl":["x"]"#)
        )
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertEqual(model.serverName(at: ServerEndpoint(userInput: "rabbit.local")), "The Den")
        assertReported()
    }

    func testAHealthWhoseRequiredFieldsDoNotReadTakesTheirDefaults() async throws {
        let features = #""features":["season-passes"]"#
        transport.routes["GET /health"] = (
            .ok,
            Self.health(
                status: "7", setupRequired: #""no""#, passwordReset: "1", #""serverName":"The Den""#, features)
        )
        let server = try await model.check("rabbit.local")
        XCTAssertEqual(model.serverName(at: server), "The Den")
        let health = try await server.client(token: nil, transport: transport).getHealth().ok.body.json
        XCTAssertEqual(health.status, .ok)
        XCTAssertFalse(health.setupRequired)
        XCTAssertFalse(health.passwordReset)
        XCTAssertTrue(
            server.features.has(ServerFeature(name: "season-passes", since: "0.70.0")),
            "a field no model holds is still passed on")
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        XCTAssertEqual(model.phase, .choosingProfile)
        assertReported()
    }

    func testAHealthWhoseVersionDoesNotReadIsNoServer() async throws {
        for version in ["7", "null"] {
            transport.routes["GET /health"] = (.ok, Self.health(version: version))
            do {
                _ = try await model.check("rabbit.local")
                XCTFail("version \(version) read")
            } catch {
                XCTAssertNotNil(error as? AppError)
            }
        }
        XCTAssertTrue(ErrorReports.recent.withLock { $0 }.filter { $0.context == "getHealth" }.isEmpty)
    }

    private func rediscovered(_ body: String) async -> Bool {
        let network = FakeNetwork()
        network.found = [KeyFixture.found("192.168.1.40", id: KeyFixture.serverId)]
        let transport = RoutingTransport()
        transport.respond = { $0.path == "/health" ? (.ok, body) : nil }
        let endpoint = ServerEndpoint(baseURL: URL(string: "http://192.168.1.20:8477")!)
        endpoint.route.adopt(pin: KeyFixture.pin, serverId: KeyFixture.serverId)
        endpoint.route.use(network: network.network, transport: transport) { _ in }
        return await endpoint.route.rediscover()
    }

    func testAProbeOfAHealthWithFieldsThatDoNotReadStillFindsThisServer() async {
        let id = #""serverId":"\#(KeyFixture.serverId)""#
        let found = await rediscovered(
            Self.health(status: "7", passwordReset: #""yes""#, id, #""timeZone":5"#, #""publicUrl":3"#))
        XCTAssertTrue(found)
    }

    func testAProbeNeedsTheVersionAndTheServersIdToRead() async {
        let id = #""serverId":"\#(KeyFixture.serverId)""#
        let unversioned = await rediscovered(Self.health(version: "7", id))
        XCTAssertFalse(unversioned)
        let unidentified = await rediscovered(Self.health(#""serverId":7"#))
        XCTAssertFalse(unidentified)
    }
}
