import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class ServerFeaturesTests: XCTestCase {
    private static let feature = ServerFeature(name: "season-passes", since: "0.70.0")

    private func features(afterHealth health: String) async throws -> ServerFeatures {
        let endpoint = ServerEndpoint(baseURL: URL(string: "https://media.example.test:8477")!)
        let transport = RoutingTransport(["GET /health": (.ok, health)])
        let answered = try await endpoint.client(token: nil, transport: transport).getHealth().ok.body.json
        XCTAssertEqual(answered.status, .ok, "the Health read on past the features")
        return endpoint.features
    }

    func testAFeatureTheServersHealthListsIsThere() async throws {
        let features = try await features(
            afterHealth:
                #"{"status":"ok","version":"0.70.0","setupRequired":false,"passwordReset":false,"#
                + #""features":["future-feature","season-passes"]}"#)
        XCTAssertTrue(features.has(Self.feature))
        XCTAssertFalse(features.has(ServerFeature(name: "watch-parties", since: "0.70.0")))
    }

    func testAHealthWithoutFeaturesHasNone() async throws {
        let features = try await features(afterHealth: Fixtures.health)
        XCTAssertFalse(features.has(Self.feature))
    }

    func testNoFeatureIsThereBeforeHealthAnswers() {
        XCTAssertFalse(ServerEndpoint(baseURL: URL(string: "https://media.example.test")!).features.has(Self.feature))
    }

    /// Every server this build supports has a feature introduced at or before `ActionQueue.replayVersion`.
    private static func dead(_ features: [ServerFeature]) -> [String] {
        features.filter { !VersionMismatch.precedes(ActionQueue.replayVersion, $0.since) }.map(\.name)
    }

    func testNoFeatureGateIsOlderThanTheOldestServerSupported() {
        XCTAssertEqual(
            Self.dead(ServerFeature.known), [],
            "every server from ActionQueue.replayVersion on has these, so their gates are dead code: remove them")
        XCTAssertEqual(
            Self.dead([
                ServerFeature(name: "at-the-floor", since: ActionQueue.replayVersion),
                ServerFeature(name: "before-it", since: "0.59.0"), Self.feature,
            ]), ["at-the-floor", "before-it"], "the check finds a dead gate")
    }
}
