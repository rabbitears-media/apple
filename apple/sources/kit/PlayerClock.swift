import AVFoundation
import SwiftUI

/// When what a player shows of its output may have changed. A view that reads
/// `beat` runs again as time passes, and not at all while playback is paused;
/// one that reads `paused` or `external` runs again when that changes.
@MainActor
@Observable
public final class PlayerClock {
    public private(set) var beat = 0
    public internal(set) var paused: Bool
    public internal(set) var external: Bool
    @ObservationIgnored private var source: AnyObject?

    public init(paused: Bool = true, external: Bool = false) {
        (self.paused, self.external) = (paused, external)
    }

    /// Follows an AVPlayer by its own observers.
    public convenience init(player: AVPlayer) {
        self.init(paused: player.timeControlStatus == .paused, external: player.isExternalPlaybackActive)
        source = AVPlayerBeats(player, for: self)
    }

    func pulse() { beat += 1 }
}

/// Not isolated to the main actor, so its plain deinit removes the time observer: an `isolated deinit` aborts in
/// swift_task_deinitOnExecutor on tvOS 26.0.
private final class AVPlayerBeats {
    private let player: AVPlayer
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []

    init(_ player: AVPlayer, for clock: PlayerClock) {
        self.player = player
        // AVPlayer calls this as time advances and when it jumps, so a seek while paused shows.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4), queue: .main
        ) { [weak clock] _ in
            MainActor.assumeIsolated { clock?.pulse() }
        }
        observations = [
            player.observe(\.timeControlStatus) { [weak clock] player, _ in
                let paused = player.timeControlStatus == .paused
                Task { @MainActor in
                    clock?.paused = paused
                    clock?.pulse()
                }
            },
            player.observe(\.isExternalPlaybackActive) { [weak clock] player, _ in
                let external = player.isExternalPlaybackActive
                Task { @MainActor in clock?.external = external }
            },
            // The duration arrives with the item, which may be before any time passes.
            player.observe(\.currentItem?.duration) { [weak clock] _, _ in
                Task { @MainActor in clock?.pulse() }
            },
        ]
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }
}

extension MusicPlayer {
    /// The clock of the output in play, which casting changes.
    public var clock: PlayerClock { output.clock }
}

/// Runs its content again on each beat of the clock, so only what shows
/// time is rebuilt as it passes.
public struct PlayerBeat<Content: View>: View {
    private let clock: PlayerClock
    private let content: () -> Content

    public init(clock: PlayerClock, @ViewBuilder content: @escaping () -> Content) {
        (self.clock, self.content) = (clock, content)
    }

    public var body: some View {
        _ = clock.beat
        return content()
    }
}
