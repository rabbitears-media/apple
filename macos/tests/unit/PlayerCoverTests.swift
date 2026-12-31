import AppKit
import RabbitEarsAPI
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// A screen a full-window player covers reads nothing for what changes
/// behind it, then reads once for all of it as the player is closed or set aside.
@MainActor
final class PlayerCoverTests: XCTestCase {
    @Observable
    final class Stage {
        var covered = false
        var phase = ScenePhase.active
        var also = 0
        var reads = 0
        var tab = 0
    }

    private struct Behind: View {
        let stage: Stage
        let home: HomeModel?
        let catalog: CatalogModel

        var body: some View {
            Group {
                if let home {
                    Color.clear.reloadingHome(home, with: catalog, also: stage.also)
                } else {
                    Color.clear.refreshingOnWatch(of: [20]) { stage.reads += 1 }
                }
            }
            .environment(\.playerCovers, stage.covered)
            .environment(\.scenePhase, stage.phase)
        }
    }

    /// Home in a tab, beside another to leave it for.
    private struct HomeTab: View {
        @Bindable var stage: Stage
        let home: HomeModel
        let catalog: CatalogModel

        var body: some View {
            TabView(selection: $stage.tab) {
                Color.clear.reloadingHome(home, with: catalog, also: stage.also).tabItem { Text("Home") }.tag(0)
                Color.clear.tabItem { Text("Other") }.tag(1)
            }
            .environment(\.scenePhase, .active)
        }
    }

    private let homePath = "/profiles/\(UID.n(1))/home"
    private var transport: RoutingTransport!
    private var model: AppModel!
    private var fixture: ReplicaFixture!
    private var window: NSWindow?

    override func setUp() async throws {
        transport = RoutingTransport([
            "POST /auth/sign-in": (.created, Fixtures.signedIn),
            "GET /me": (.ok, Fixtures.me),
            "POST /profiles/\(UID.n(1))/unlock": (.noContent, ""),
            "GET \(homePath)": (.ok, #"{"rows":[]}"#),
            "GET /playback/sessions": (.ok, Fixtures.page([])),
            "POST /playback/sessions": (.created, Fixtures.audioStream(1)),
        ])
        model = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        // A loopback server, so a player's stream fails at once rather than reaching the network.
        try await model.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        try await model.choose(model.profiles[0])
        fixture = ReplicaFixture()
        try XCTUnwrap(model.sync).replica.adopt(
            fixture.v1File { db in
                try db.account(1, "Avery")
                try db.library(1, "movies")
                try db.item(20, "movie", "Dune")
            })
    }

    override func tearDown() async throws {
        window?.close()
        fixture.remove()
    }

    func testHomeLoadsOnceAsUncoveredForAllThatChangedBehindThePlayer() async throws {
        let stage = try await stage(home: HomeModel())
        let start = loads()
        stage.covered = true
        try await settle()

        changed(.library)
        changed(.stations)
        changed(.household)
        stage.also += 1
        try await settle()
        XCTAssertEqual(loads(), start, "nothing loads behind the player")

        stage.covered = false
        try await until { self.loads() == start + 1 }
        try await settle()
        XCTAssertEqual(loads(), start + 1, "one load for all it missed")
    }

    func testHomeUncoveredWithNothingMissedLoadsNothingButAReturnFromTheBackgroundMissedIsALoad() async throws {
        let stage = try await stage(home: HomeModel())
        let start = loads()
        stage.covered = true
        try await settle()
        stage.covered = false
        try await settle()
        XCTAssertEqual(loads(), start, "nothing missed")

        stage.phase = .inactive
        try await settle()
        stage.phase = .active
        try await settle()
        XCTAssertEqual(loads(), start, "an alert or Control Center over the app is no return to it")

        stage.covered = true
        try await settle()
        stage.phase = .background
        try await settle()
        stage.phase = .active
        try await settle()
        XCTAssertEqual(loads(), start)
        stage.covered = false
        try await until { self.loads() == start + 1 }
        try await settle()
        XCTAssertEqual(loads(), start + 1, "back from the background behind the player, its cause as it was")
    }

    /// A cause changing in the same update as the player closes.
    func testUncoveredAsACauseChangesHomeLoadsOnce() async throws {
        let stage = try await stage(home: HomeModel())
        let start = loads()
        stage.covered = true
        try await settle()
        changed(.library)
        try await settle()

        stage.covered = false
        stage.also += 1
        try await until { self.loads() == start + 1 }
        try await settle()
        XCTAssertEqual(loads(), start + 1)
    }

    func testAScreenBehindThePlayerReadsOnceUncoveredForTheWatchChangesItMissed() async throws {
        let stage = try await stage(home: nil)
        let start = stage.reads
        stage.covered = true
        try await settle()

        watched(20)
        try await settle()
        watched(20)
        try await settle()
        XCTAssertEqual(stage.reads, start, "nothing reads behind the player")

        stage.covered = false
        try await until { stage.reads == start + 1 }
        try await settle()
        XCTAssertEqual(stage.reads, start + 1, "one catch-up read")

        stage.covered = true
        try await settle()
        stage.covered = false
        try await settle()
        XCTAssertEqual(stage.reads, start + 1, "nothing heard behind the player")

        watched(20)
        try await until { stage.reads == start + 2 }
    }

    /// The window's own players: the one playing covers Home, picture in picture sets it aside.
    func testThePlayerCoversHomeUntilPictureInPictureSetsItAsideOrItCloses() async throws {
        let browser = Browser()
        host(
            MainView(nowPlaying: SystemNowPlayingCenter { _ in nil }, browser: browser).environment(model)
                .environment(MainWindowState())
                // An offscreen window is otherwise never active, and Home loads only in one that is.
                .environment(\.scenePhase, .active), width: 1200, height: 760)
        try await until { self.loads() >= 1 }
        // Past the load signing in's commits ask a second after the last.
        try await Task.sleep(for: .seconds(2))
        let start = loads()

        browser.playing = PlayRequest(item: Fixtures.decode(Fixtures.item(20, "movie", "Dune"), as: Item.self))
        try await settle()
        changed(.library)
        try await settle()
        XCTAssertEqual(loads(), start, "covered from the start of playback")

        browser.pictureInPicture = true
        try await until { self.loads() == start + 1 }

        browser.pictureInPicture = false
        try await settle()
        changed(.library)
        try await settle()
        XCTAssertEqual(loads(), start + 1, "covered again as the player comes back from picture in picture")

        browser.playing = nil
        try await until { self.loads() == start + 2 }
        try await settle()
        XCTAssertEqual(loads(), start + 2)
    }

    /// A window covered by others, minimized or hidden with the app holds Home as a player over it does.
    func testAWindowOutOfSightHoldsHomeUntilItCanBeSeen() async throws {
        let browser = Browser()
        host(
            MainView(nowPlaying: SystemNowPlayingCenter { _ in nil }, browser: browser).environment(model)
                .environment(MainWindowState()).environment(\.scenePhase, .active), width: 1200, height: 760)
        try await until { self.loads() >= 1 }
        try await Task.sleep(for: .seconds(2))
        let start = loads()

        browser.visible = false
        try await settle()
        changed(.library)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(loads(), start, "nothing loads out of sight")

        browser.visible = true
        try await until { self.loads() == start + 1 }
    }

    /// Full loads of Home, not its watch rows alone.
    private func loads() -> Int { transport.queries(.get, homePath).filter { !$0.contains("rows=") }.count }

    private func changed(_ group: Replica.Group) {
        model.live.changed(Replica.Change(group: group, scope: .all), heardBy: 1)
    }

    private func watched(_ item: UID) {
        model.live.changed(rows(.watched, ["watch_state": [key(1, item)]]), heardBy: 1)
    }

    private func catalog() throws -> CatalogModel {
        let sync = try XCTUnwrap(model.sync)
        return CatalogModel(
            client: try XCTUnwrap(model.client), replica: sync.replica, queue: sync.queue, profileId: 1)
    }

    /// Home, or a screen of the title 20, shown and settled after what signing in set off, whose
    /// commits Home loads for a second after the last.
    private func stage(home: HomeModel?) async throws -> Stage {
        let stage = Stage()
        host(Behind(stage: stage, home: home, catalog: try catalog()).environment(model), width: 200, height: 200)
        try await Task.sleep(for: .seconds(2))
        return stage
    }

    private func host(_ view: some View, width: Double, height: Double) {
        let controller = NSHostingController(rootView: AnyView(view))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        self.window = window
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }
}

/// Home out of view, as another tab shows.
extension PlayerCoverTests {
    func testBackToHomeLoadsItOnlyForACauseChangedWhileAway() async throws {
        let stage = Stage()
        let catalog = try catalog()
        host(HomeTab(stage: stage, home: HomeModel(), catalog: catalog).environment(model), width: 400, height: 300)
        try await Task.sleep(for: .seconds(2))
        let start = loads()
        XCTAssertGreaterThan(start, 0)
        stage.tab = 1
        try await settle()
        stage.tab = 0
        try await settle()
        XCTAssertEqual(loads(), start, "back with nothing changed")

        stage.tab = 1
        try await settle()
        stage.also += 1
        changed(.household)
        try await settle()
        XCTAssertEqual(loads(), start, "nothing loads out of view")
        stage.tab = 0
        try await until { self.loads() == start + 1 }
        try await settle()
        XCTAssertEqual(loads(), start + 1, "one load for all it missed")
    }
}

/// Home in view, as each kind of change asks for it.
extension PlayerCoverTests {
    func testABurstOfLibraryAndProfileCommitsLoadsHomeOnceASecondAfterTheLast() async throws {
        let stage = try await stage(home: HomeModel())
        let start = loads()
        for group in [Replica.Group.library, .household, .library, .library] {
            changed(group)
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(loads(), start, "each commit of a sync's burst waits for the next")
        try await until { self.loads() == start + 1 }
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(loads(), start + 1, "one load for the burst")

        stage.also += 1
        try await settle()
        XCTAssertEqual(loads(), start + 2, "any other cause at once")
    }

    func testAProgramStartingOrEndingOrAStationsCommitReloadsTheOnNowRowAlone() async throws {
        let stage = try await stage(home: HomeModel())
        let (start, aired) = (loads(), onNowLoads())
        model.live.aired()
        try await until { self.onNowLoads() == aired + 1 }
        changed(.stations)
        try await until { self.onNowLoads() == aired + 2 }
        try await settle()
        XCTAssertEqual(loads(), start, "Home is not loaded whole")

        stage.covered = true
        try await settle()
        model.live.aired()
        try await settle()
        XCTAssertEqual(onNowLoads(), aired + 2, "nothing behind the player")
        stage.covered = false
        try await until { self.loads() == start + 1 }
    }

    func testAProgramOfAStationHomeShowsEndingReloadsTheOnNowRow() async throws {
        let ends = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3))
        let lantern = Fixtures.program(20, "The Lantern Keeper", ends: ends)
        let station: Station = Fixtures.decode(
            Fixtures.station(5, "The Big Screen", onAir: Fixtures.onAir("on_air", now: lantern)))
        let home = Home(rows: [HomeRow(kind: .onNow, entries: [HomeEntry(station: station)])])
        let body = try XCTUnwrap(String(bytes: DownloadStore.encoder.encode(home), encoding: .utf8))
        transport.routes["GET \(homePath)"] = (.ok, body)
        _ = try await stage(home: HomeModel())
        XCTAssertEqual(onNowLoads(), 0)
        try await until { self.onNowLoads() == 1 }
        XCTAssertEqual(model.live.onAir, 1, "one wake, as The Lantern Keeper ends")
    }

    private func onNowLoads() -> Int {
        transport.queries(.get, homePath).filter { $0.hasSuffix("&rows=on_now") }.count
    }
}
