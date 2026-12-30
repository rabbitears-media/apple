import AppKit
import SwiftUI
import XCTest

@testable import RabbitEarsKit

/// A view following a clock runs again on each beat; one that does not runs only with the view around it.
@MainActor
final class PlayerBeatTests: XCTestCase {
    final class Runs {
        var count = 0
    }

    private var window: NSWindow?

    override func tearDown() async throws { window?.close() }

    func testOnlyAFollowingViewRunsOnEachBeat() async throws {
        let clock = PlayerClock(paused: false)
        let (following, still) = (Runs(), Runs())
        host(
            VStack {
                PlayerBeat(clock: clock) { Text("\(Self.run(following))") }
                PlayerBeat(clock: clock, following: false) { Text("\(Self.run(still))") }
            })
        try await until { following.count > 0 && still.count > 0 }
        let (followed, stood) = (following.count, still.count)
        for _ in 0..<3 {
            clock.pulse()
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThanOrEqual(following.count, followed + 3)
        XCTAssertEqual(still.count, stood, "a view that does not follow ran on a beat")
    }

    private static func run(_ runs: Runs) -> Int {
        runs.count += 1
        return runs.count
    }

    private func host(_ view: some View) {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view)
        self.window = window
    }
}
