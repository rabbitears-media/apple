import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A launch or sign-in against a server of another release than this build's, through the generated client's
/// own decoding: a server that answers is never called unreachable, and its Health version says which is behind.
@MainActor
final class VersionMismatchTests: XCTestCase {
    var store: MemoryCredentialStore!
    var transport: RoutingTransport!
    var model: AppModel!

    override func setUp() async throws {
        store = MemoryCredentialStore()
        store.server = URL(string: "https://media.example.test:8477")
        store.token = "old"
        transport = RoutingTransport([
            "GET /me": (.ok, Fixtures.me),
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
        ])
        model = AppModel(
            store: store, deviceName: "Test Mac", transport: transport, replicaDirectory: Fixtures.replicas)
    }

    /// Me as server 0.59.1 sends it, before skipSegments.
    static let me0591 = Fixtures.me.replacing(#","skipSegments":false"#, with: "")
    /// A Me this build can't read, even leniently: it lacks the active profile a launch needs.
    static let unreadable = Fixtures.me.replacing(#""activeProfileId":"\#(UID.n(1))","#, with: "")

    static func health(_ version: String) -> String {
        #"{"status":"ok","version":"\#(version)","setupRequired":false,"passwordReset":false}"#
    }

    /// skipSegments is optional from 0.61.1: an older server's Me without it reads, with Intros and Credits off.
    func testAMeWithoutSkipSegmentsLaunchesWithoutIntrosAndCredits() async {
        transport.routes["GET /me"] = (.ok, Self.me0591)
        transport.routes["GET /health"] = (.ok, Self.health("0.59.1"))
        await model.restore()
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertNil(model.me?.skipSegments)
        XCTAssertFalse(model.offersSkipSegments)
    }

    /// A Me missing a field this build requires beyond what a launch needs still launches, with the feature
    /// that field drives off, and the failure goes to the server's Logs.
    func testAMeWithAFieldThatDoesNotReadLaunchesWithItsFeatureOff() async {
        transport.routes["GET /me"] = (.ok, Fixtures.me.replacing(#""requests":false,"#, with: #""requests":"yes","#))
        await model.restore()
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertEqual(model.me?.requests, false)
        XCTAssertEqual(model.me?.skipSegments, false, "what reads is kept")
        XCTAssertEqual(model.me?.household?.name, "Avery")
        XCTAssertTrue(
            ErrorReports.recent.withLock { $0 }.contains {
                $0.context == "getMe" && $0.detail == "Me read without what did not read"
            })
    }

    func testAProfileThatDoesNotReadIsLeftOutAndAnOptionalPartThatDoesNotReadIsDropped() async {
        let me = Fixtures.me
            .replacing(#""name":"Robin","isAdmin":false"#, with: #""name":"Robin""#)
            .replacing(#""household":{"id""#, with: #""household":{"key""#)
        transport.routes["GET /me"] = (.ok, me)
        await model.restore()
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertEqual(model.profiles.map(\.name), ["Avery"])
        XCTAssertNil(model.me?.household)
        XCTAssertEqual(model.me?.gravatar, false)
    }

    func testSigningInWithAMeMissingAFieldOfItsOwnSignsIn() async throws {
        let me = Fixtures.me.replacing(#""gravatar":false,"#, with: "")
        transport.routes["POST /auth/sign-in"] = (.created, #"{"token":"tok-1","me":\#(me)}"#)
        try await model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertEqual(model.me?.gravatar, false)
        XCTAssertEqual(store.token, "tok-1")
        XCTAssertTrue(ErrorReports.recent.withLock { $0 }.contains { $0.context == "signIn" })
    }

    func testAServerOlderThanTheReplayVersionNeedsAnUpdate() async {
        transport.routes["GET /me"] = (.ok, Self.unreadable)
        transport.routes["GET /health"] = (.ok, Self.health("0.59.1"))
        await model.restore()
        let behind = VersionMismatch.serverBehind(host: "media.example.test:8477", server: "0.59.1")
        XCTAssertEqual(model.phase, .mismatched(behind))
        XCTAssertEqual(behind.title, "This server needs an update")
        XCTAssertEqual(
            behind.detail,
            "media.example.test:8477 runs Rabbit Ears 0.59.1. This app needs \(ActionQueue.replayVersion) or later.")
        XCTAssertEqual(store.token, "old", "the session is kept for Try Again")
        XCTAssertTrue(
            ErrorReports.recent.withLock { $0 }.contains {
                $0.context == "getMe" && $0.detail?.contains("HTTP 200") == true
            },
            "the answer that did not read goes to the server's Logs")

        transport.routes["GET /me"] = (.ok, Fixtures.me)
        transport.routes["GET /health"] = (.ok, Self.health(ActionQueue.apiVersion))
        await model.restore()
        XCTAssertEqual(model.phase, .choosingProfile, "Try Again once the server is updated")
    }

    func testAServerAtTheFloorWhoseMeDoesNotReadDoesNotMatch() async {
        transport.routes["GET /me"] = (.ok, Self.unreadable)
        transport.routes["GET /health"] = (.ok, Self.health(ActionQueue.replayVersion))
        await model.restore()
        let differs = VersionMismatch.differs(host: "media.example.test:8477", server: ActionQueue.replayVersion)
        XCTAssertEqual(model.phase, .mismatched(differs))
        XCTAssertEqual(differs.title, "This app and the server don’t match")
        XCTAssertEqual(
            differs.detail,
            "media.example.test:8477 runs Rabbit Ears \(ActionQueue.replayVersion); this app was built for "
                + "\(ActionQueue.apiVersion). Update whichever is older.")
        XCTAssertEqual(store.token, "old")
    }

    func testANewerServerWhoseMeDoesNotReadDoesNotMatch() async {
        transport.routes["GET /me"] = (.ok, Self.unreadable)
        transport.routes["GET /health"] = (.ok, Self.health("0.70.0"))
        await model.restore()
        XCTAssertEqual(model.phase, .mismatched(.differs(host: "media.example.test:8477", server: "0.70.0")))
    }

    func testAHealthThatDoesNotReadEitherStillDoesNotMatch() async {
        transport.routes["GET /me"] = (.ok, Self.unreadable)
        transport.routes["GET /health"] = (.ok, #"{"status":"ok"}"#)
        await model.restore()
        let differs = VersionMismatch.differs(host: "media.example.test:8477", server: nil)
        XCTAssertEqual(model.phase, .mismatched(differs))
        XCTAssertEqual(
            differs.detail,
            "media.example.test:8477 runs a Rabbit Ears this app can’t read; this app was built for "
                + "\(ActionQueue.apiVersion). Update whichever is older.")
    }

    /// The server refuses a client below its floor, Health aside: the app asks for its own update, never
    /// signing out or calling the server unreachable.
    func testAServerThatRefusesThisAppAsTooOldAsksForAnAppUpdate() async {
        transport.routes["GET /me"] = (.upgradeRequired, Fixtures.error("client_too_old"))
        transport.routes["GET /health"] = (.ok, Self.health("0.90.0"))
        await model.restore()
        let behind = VersionMismatch.clientBehind(host: "media.example.test:8477")
        XCTAssertEqual(model.phase, .mismatched(behind))
        XCTAssertEqual(behind.title, "This app needs an update")
        XCTAssertEqual(
            behind.detail, "media.example.test:8477 no longer supports this version. Update Rabbit Ears to continue.")
        XCTAssertEqual(store.token, "old")
    }

    /// A launch that opens on the kept Me learns of the refusal from the server's Me that follows.
    func testAServerThatRefusesThisAppAsTooOldAfterAKeptLaunchAsksForAnAppUpdate() async throws {
        let app = try SyncedApp()
        defer { app.remove() }
        _ = try await app.synced()
        app.routes.routes["GET /me"] = (.upgradeRequired, Fixtures.error("client_too_old"))
        let relaunched = app.relaunch()
        await relaunched.restore()
        XCTAssertEqual(relaunched.phase, .mismatched(.clientBehind(host: "rabbit.local")))
        XCTAssertEqual(app.store.token, "tok-1")
    }

    func testSigningInToAServerThatRefusesThisAppAsTooOldAsksForAnAppUpdate() async {
        transport.routes["POST /auth/sign-in"] = (.upgradeRequired, Fixtures.error("client_too_old"))
        await assertThrows(.mismatch(.clientBehind(host: "rabbit.local"))) {
            try await self.model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        }
    }

    func testNoAnswerIsStillUnreachable() async {
        transport.failure = URLError(.cannotConnectToHost)
        await model.restore()
        XCTAssertEqual(model.phase, .unreachable)
        XCTAssertEqual(store.token, "old")
    }

    /// A proxy before a stopped server answers Me and Health alike with an error page: no server to match.
    func testAnErrorStatusFromHealthTooIsUnreachable() async {
        transport.routes["GET /me"] = (.ok, Self.unreadable)
        transport.routes["GET /health"] = (.badGateway, "")
        await model.restore()
        XCTAssertEqual(model.phase, .unreachable)
    }

    func testTheServersOwnUnauthorizedStillSignsOut() async {
        transport.routes["GET /me"] = (.unauthorized, Fixtures.error("unauthorized"))
        transport.routes["GET /health"] = (.ok, Self.health("0.59.1"))
        await model.restore()
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertNil(store.token)
    }

    func testSigningInToAnOlderServerSaysItNeedsAnUpdate() async {
        transport.routes["POST /auth/sign-in"] = (.created, #"{"token":"tok-1","me":\#(Self.unreadable)}"#)
        transport.routes["GET /health"] = (.ok, Self.health("0.59.1"))
        await assertThrows(.mismatch(.serverBehind(host: "rabbit.local", server: "0.59.1"))) {
            try await self.model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        }
        XCTAssertEqual(
            AppError.mismatch(.serverBehind(host: "rabbit.local", server: "0.59.1")).localizedDescription,
            "This server needs an update. rabbit.local runs Rabbit Ears 0.59.1. This app needs "
                + "\(ActionQueue.replayVersion) or later.")
    }

    func testAWrongPasswordAtAnOlderServerIsStillAWrongPassword() async {
        transport.routes["POST /auth/sign-in"] = (.unauthorized, Fixtures.error("unauthorized"))
        transport.routes["GET /health"] = (.ok, Self.health("0.59.1"))
        await assertThrows(.wrongCredentials) {
            try await self.model.signIn(server: "rabbit.local", email: "a@example.test", password: "x")
        }
    }

    func testATVLinkedAtANewerServerWhoseMeDoesNotReadDoesNotMatch() async throws {
        let link = DeviceLink(id: 5, code: "7KQ4MN", link: "", expiresAt: Date(), pollToken: "p")
        let me = Self.unreadable
        transport.routes["GET /device-links/\(UID.n(5))"] =
            (.ok, #"{"status":"approved","expiresAt":"2026-01-01T00:10:00Z","signIn":{"token":"t","me":\#(me)}}"#)
        transport.routes["GET /health"] = (.ok, Self.health("0.70.0"))
        let server = try XCTUnwrap(ServerEndpoint(userInput: "rabbit.local"))
        await assertThrows(.mismatch(.differs(host: "rabbit.local", server: "0.70.0"))) {
            _ = try await self.model.pollLink(link, server: server)
        }
    }

    /// A newer server's values this build doesn't list, and fields it doesn't know, don't stop a launch.
    func testANewerServersUnknownValuesAndFieldsStillLaunch() async {
        let me = Fixtures.me
            .replacing(#""platform":"macos""#, with: #""platform":"visionos""#)
            .replacing(#""filterMode":"ratings""#, with: #""filterMode":"curated""#)
            .replacing(#""kind":"kid""#, with: #""kind":"teen""#)
            .replacing(#""skipSegments":false"#, with: #""skipSegments":false,"seasonPasses":{"on":true}"#)
        transport.routes["GET /me"] = (.ok, me)
        transport.routes["GET /health"] = (.ok, Self.health("0.70.0"))
        await model.restore()
        XCTAssertEqual(model.phase, .choosingProfile)
        XCTAssertEqual(model.profiles.map(\.kind.rawValue), ["adult", "teen"])
    }
}
