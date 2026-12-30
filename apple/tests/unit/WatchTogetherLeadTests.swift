import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// What a member tells the server about its link, and keeping the poll held.
@MainActor
final class WatchTogetherLeadTests: XCTestCase {
    var transport: RoutingTransport!
    var model: WatchTogetherModel!
    var output: FakeOutput!
    let clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        transport = RoutingTransport()
        output = FakeOutput()
        model = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20, now: { [unowned self] in clock })
    }

    func testTheLatestQuickRoundTripIsReportedOnHeldPollsAndActions() async {
        transport.routes["POST /watch-together"] = (
            .created, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        await model.open()
        model.attach(output)
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        transport.routes["PUT /watch-together/\(UID.n(5))/state"] = (
            .ok, Fixtures.together(status: "joined", joined: true, playing: true, version: 3)
        )
        await model.play()
        await model.poll(held: true)
        await model.poll()
        await model.poll(held: true)
        await model.play()
        XCTAssertEqual(
            transport.queries(.put, "/watch-together/\(UID.n(5))/state"), ["waits=true", "rttMs=0&waits=true"],
            "the first action had no round trip to report")
        XCTAssertEqual(
            transport.queries(.get, "/watch-together/\(UID.n(5))"),
            ["afterVersion=3&rttMs=0&waits=true", "rttMs=0&waits=true", "afterVersion=3&rttMs=0&waits=true"])
    }

    /// A step of this device's clock, as a time server's correction, puts the offset out by as much.
    func testAStepOfTheDevicesClockSamplesTheServersAgain() async throws {
        let together = "/watch-together/\(UID.n(5))"
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        transport.routes["GET \(together)"] = (
            .ok, Fixtures.together(status: "joined", joined: true, serverTime: 1_000_060_000)
        )
        await model.open()
        let running = Task { await model.run() }
        try await until("sampling is done") {
            transport.queries(.get, together).contains { $0.contains("afterVersion=") }
        }
        XCTAssertEqual(model.offsetMs, 60_000)
        transport.routes["GET \(together)"] = (
            .ok, Fixtures.together(status: "joined", joined: true, serverTime: 1_000_065_000)
        )
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await until { model.offsetMs == 65_000 }
        running.cancel()
        await running.value
    }

    func testAHoldThatRanOutIsAskedAgainAtOnce() async throws {
        var ticks = 0.0
        let ticking = WatchTogetherModel(
            client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
            profileId: 1, itemId: 20,
            now: {
                ticks += 30
                return Date(timeIntervalSince1970: 1_000_000 + ticks)
            })
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        transport.routes["GET /watch-together/\(UID.n(5))"] = (
            .ok, Fixtures.together(status: "joined", joined: true, version: 2)
        )
        await ticking.open()
        let running = Task { await ticking.run() }
        try await Task.sleep(for: .milliseconds(400))
        running.cancel()
        await running.value
        let held = transport.queries(.get, "/watch-together/\(UID.n(5))").filter { $0.contains("afterVersion=") }
        XCTAssertGreaterThan(held.count, 2, "an unchanged answer that took 30 s waits for nothing")
    }

    /// A failed poll, clock samples among them, is asked again after a second, then two, and so on.
    func testFailingPollsWaitLongerEachTime() async throws {
        let together = "/watch-together/\(UID.n(5))"
        transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
        transport.routes["GET \(together)"] = (.badGateway, "")
        await model.open()
        let running = Task { await model.run() }
        try await Task.sleep(for: .milliseconds(1_500))
        let polls = transport.queries(.get, together).count
        running.cancel()
        await running.value
        XCTAssertEqual(polls, 2, "at once and a second later; the next waits two")
    }

    /// Signed out or locked, the server answers no poll, so none is asked.
    func testTheServerRefusingThisDeviceStopsThePoll() async throws {
        let refusals: [(HTTPResponse.Status, String)] = [
            (.unauthorized, "unauthorized"), (.forbidden, "device_locked"),
        ]
        for (status, code) in refusals {
            let transport = RoutingTransport()
            let model = WatchTogetherModel(
                client: ServerEndpoint(userInput: "192.168.1.9")!.client(token: "t", transport: transport),
                profileId: 1, itemId: 20, now: { [unowned self] in clock })
            let together = "/watch-together/\(UID.n(5))"
            transport.routes["POST /watch-together"] = (.created, Fixtures.together(host: (1, "Avery")))
            transport.routes["GET \(together)"] = (status, Fixtures.error(code))
            await model.open()
            let running = Task { await model.run() }
            try await Task.sleep(for: .milliseconds(1_300))
            let polls = transport.queries(.get, together).count
            running.cancel()
            await running.value
            XCTAssertEqual(polls, 1, code)
        }
    }
}
