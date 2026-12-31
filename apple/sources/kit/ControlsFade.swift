import AVFoundation
import SwiftUI

/// How a player's controls leave once there is no activity: they start
/// fading after `delay` seconds (`remoteDelay` on a remote, which is slower
/// than a pointer) and are gone `fade` seconds later. Gone means out of the
/// hierarchy, so nothing unseen takes a click, a tap, focus or VoiceOver.
public enum ControlsFade {
    public static let delay = 2.0
    public static let remoteDelay = 3.0
    public static let fade = 1.0
    public static let animation = Animation.easeOut(duration: fade)

    /// True once `player` is still playing `delay` seconds after it was
    /// found playing, however long playback takes to start or resume, and
    /// whatever starts it; false once the task is cancelled.
    @MainActor
    public static func idle(_ player: AVPlayer, for delay: Double) async -> Bool {
        // Buffered, so a change that comes between two waits is not lost.
        let (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let observation = player.observe(\.timeControlStatus, options: .initial) { _, _ in changed.yield() }
        defer { observation.invalidate() }
        var waiting = changes.makeAsyncIterator()
        while await waiting.next() != nil {
            guard player.timeControlStatus == .playing else { continue }
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled, player.timeControlStatus == .playing { return true }
        }
        return false
    }
}

/// A player's controls as `ControlsFade` takes them away: back on any activity, faded once playback has
/// gone on idle, then gone.
@MainActor
@Observable
public final class ControlsVisibility {
    public private(set) var shown = true
    public private(set) var gone = false
    /// Changes with each activity; the player waits out the idle in `.task(id: activity)`, through `fade`.
    public private(set) var activity = 0
    /// Activity this soon after the wait last restarted leaves it running.
    private let coalescing: Duration
    @ObservationIgnored private var restarted = ContinuousClock.now

    public init(coalescing: Duration = .zero) { self.coalescing = coalescing }

    /// Shows the controls and restarts the wait, each only on a change, so a poke at the display's rate rebuilds
    /// nothing.
    public func poke() {
        if !shown || gone { (shown, gone) = (true, false) }
        let now = ContinuousClock.now
        guard now - restarted >= coalescing else { return }
        restarted = now
        activity += 1
    }

    public func hide() { (shown, gone) = (false, true) }

    /// Once `player` has played `delay` seconds since the last activity, and unless something `holds` the
    /// controls then, fades them, at once under Reduce Motion, and takes them away a fade later. True once
    /// they are gone; activity meanwhile cancels the task and keeps them.
    @discardableResult
    public func fade(
        _ player: AVPlayer, after delay: Double, reduceMotion: Bool, unless holds: () -> Bool
    ) async -> Bool {
        guard await ControlsFade.idle(player, for: delay), !holds() else { return false }
        if !reduceMotion { withAnimation(ControlsFade.animation) { shown = false } }
        try? await Task.sleep(for: .seconds(ControlsFade.fade))
        guard !Task.isCancelled else { return false }
        hide()
        return true
    }
}
