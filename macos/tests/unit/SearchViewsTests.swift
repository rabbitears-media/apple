import AppKit
import RabbitEarsAPI
import SwiftUI
import Vision
import XCTest

@testable import RabbitEarsKit

/// The search page's results, laid out offscreen, read back and clicked.
@MainActor
final class SearchViewsTests: XCTestCase {
    private var window: NSWindow?

    override func tearDown() async throws { window?.close() }

    /// "in" finds Opening and Second Wind; choosing Opening plays it alone, with nothing up next.
    func testASongChosenInSearchPlaysAlone() async throws {
        let synced = try SyncedReplica { db in
            try db.account(1, "Avery")
            try db.library(3, "music")
            try db.artist(40, "The Example Band")
            try db.album(41, "First Light", artist: 40)
            try db.song(42, "Opening", album: 41, track: 1)
            try db.song(43, "Second Wind", album: 41, track: 2)
        }
        defer { synced.remove() }
        synced.replica.viewer = 1
        synced.transport.routes["POST /playback/sessions"] = (.created, Fixtures.audioStream(7))
        let app = try await signedIn()
        let catalog = CatalogModel(client: synced.client, replica: synced.replica, profileId: 1)
        let player = MusicPlayer(
            client: synced.client, endpoint: .default, profileId: 1, output: FakeAudioOutput(),
            capabilities: FakeCapabilities(), activateSession: {})
        try await show(
            SearchView(search: "in").environment(catalog).environment(app).environment(player)
                .environment(Browser()))

        try await TextRecognition.require()
        let found = try await shown()
        XCTAssertTrue(found.contains { $0.text.contains("Second Wind") }, "the search did not find both songs")
        let opening = try XCTUnwrap(found.first { $0.text.hasPrefix("Opening") }, "no row for Opening")
        click(at: opening.center)
        for _ in 0..<50 where player.current == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(player.current?.id, 42)
        XCTAssertEqual(player.queue.upNext.map(\.song.id), [], "the other songs found play after it")
    }

    /// The text drawn in the window, each line with its center in the window's coordinates.
    private func shown() async throws -> [(text: String, center: CGPoint)] {
        let view = try XCTUnwrap(window?.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let size = view.bounds.size
        return try await request.perform(on: try XCTUnwrap(bitmap.cgImage)).compactMap { line in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            let box = line.boundingBox.cgRect
            return (text, CGPoint(x: box.midX * size.width, y: box.midY * size.height))
        }
    }

    /// A click delivered to the window itself, never through the system's event stream.
    private func click(at point: CGPoint) {
        guard let window else { return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                window.sendEvent(event)
            }
        }
    }

    private func signedIn() async throws -> AppModel {
        let transport = RoutingTransport([
            "POST /auth/sign-in": (.created, #"{"token":"tok-1","me":\#(Fixtures.me)}"#), "GET /me": (.ok, Fixtures.me),
        ])
        let app = AppModel(
            store: MemoryCredentialStore(), deviceName: "Test Mac", transport: transport,
            replicaDirectory: Fixtures.replicas)
        try await app.signIn(server: "127.0.0.1", email: "a@example.test", password: "x")
        return app
    }

    private func show(_ view: some View) async throws {
        let controller = NSHostingController(rootView: AnyView(view))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(.init(width: 900, height: 700))
        // In the window list, as a click needs, but placed off every screen.
        window.setFrameOrigin(.init(x: -20_000, y: -20_000))
        window.orderFront(nil)
        self.window = window
        // Past the search's debounce and the replica's read.
        try await Task.sleep(for: .seconds(1.5))
    }
}
