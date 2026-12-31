import AppKit
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// A screen loading for a key loads only in view, once for each key it has not loaded.
@MainActor
final class KeyedLoadTests: XCTestCase {
    @Observable
    final class Stage {
        var key = 0
        var covered = false
        var tab = 0
        var reads = 0
    }

    /// A tab loading for `key`, beside another to leave it for. An offscreen window's stack reports no
    /// disappearance under a pushed page; its tabs do.
    private struct Keyed: View {
        @Bindable var stage: Stage
        let initial: Bool

        var body: some View {
            TabView(selection: $stage.tab) {
                Color.clear.loading(on: stage.key, initial: initial) { stage.reads += 1 }.tabItem { Text("A") }.tag(0)
                Color.clear.tabItem { Text("B") }.tag(1)
            }
            .environment(\.playerCovers, stage.covered)
        }
    }

    private var window: NSWindow?

    override func tearDown() async throws { window?.close() }

    func testItLoadsOnceUncoveredForTheKeysChangedBehindThePlayer() async throws {
        let stage = try await keyed(initial: true)
        try await until { stage.reads == 1 }
        stage.covered = true
        try await settle()
        stage.key += 1
        try await settle()
        stage.key += 1
        try await settle()
        XCTAssertEqual(stage.reads, 1, "nothing loads behind the player")

        stage.covered = false
        try await until { stage.reads == 2 }
        stage.covered = true
        try await settle()
        stage.covered = false
        try await settle()
        XCTAssertEqual(stage.reads, 2, "nothing changed behind the player")

        stage.key += 1
        try await until { stage.reads == 3 }
    }

    func testBackToItLoadsOnlyForAKeyChangedWhileAway() async throws {
        let stage = try await keyed(initial: true)
        try await until { stage.reads == 1 }
        stage.tab = 1
        try await settle()
        stage.tab = 0
        try await settle()
        XCTAssertEqual(stage.reads, 1, "back to the key it loaded")

        stage.tab = 1
        try await settle()
        stage.key += 1
        try await settle()
        XCTAssertEqual(stage.reads, 1, "nothing loads out of view")
        stage.tab = 0
        try await until { stage.reads == 2 }
        try await settle()
        XCTAssertEqual(stage.reads, 2)
    }

    func testNotInitialItLoadsNothingForTheKeyItFirstSees() async throws {
        let stage = try await keyed(initial: false)
        XCTAssertEqual(stage.reads, 0)
        stage.key += 1
        try await until { stage.reads == 1 }
    }

    private func keyed(initial: Bool) async throws -> Stage {
        let stage = Stage()
        let controller = NSHostingController(rootView: Keyed(stage: stage, initial: initial))
        controller.sizingOptions = []
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        self.window = window
        try await settle()
        return stage
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }
}
