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
    /// Holds `beat` still, as while nothing that shows time can be seen, and beats once on waking. `paused` and
    /// `external` follow on.
    @ObservationIgnored public var quiet = false {
        didSet {
            guard quiet != oldValue else { return }
            source?.ticking = !quiet
            run()
            pulse()
        }
    }
    /// Beats every 250 ms on its own while set and not quiet, for an output that reports no time as it passes.
    @ObservationIgnored var freeRunning = false {
        didSet { run() }
    }
    @ObservationIgnored private(set) var beats: Task<Void, Never>?
    @ObservationIgnored private var source: AVPlayerBeats?

    public init(paused: Bool = true, external: Bool = false) {
        (self.paused, self.external) = (paused, external)
    }

    /// Follows an AVPlayer by its own observers.
    public convenience init(player: AVPlayer) {
        self.init(paused: player.timeControlStatus == .paused, external: player.isExternalPlaybackActive)
        source = AVPlayerBeats(player, for: self)
    }

    func pulse() { if !quiet { beat += 1 } }

    private func run() {
        guard freeRunning, !quiet else {
            beats?.cancel()
            beats = nil
            return
        }
        guard beats == nil else { return }
        beats = Task { [weak self] in
            while (try? await Task.sleep(for: .milliseconds(250))) != nil, !Task.isCancelled, let self { self.pulse() }
        }
    }
}

/// Not isolated to the main actor, so its plain deinit removes the time observer: an `isolated deinit` aborts in
/// swift_task_deinitOnExecutor on tvOS 26.0.
private final class AVPlayerBeats {
    private let player: AVPlayer
    private weak var clock: PlayerClock?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []

    init(_ player: AVPlayer, for clock: PlayerClock) {
        (self.player, self.clock) = (player, clock)
        ticking = true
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

    /// Whether the periodic time observer is on. AVPlayer calls it as time advances and when it jumps, so a seek
    /// while paused shows.
    var ticking: Bool {
        get { timeObserver != nil }
        set {
            if newValue, timeObserver == nil {
                timeObserver = player.addPeriodicTimeObserver(
                    forInterval: CMTime(value: 1, timescale: 4), queue: .main
                ) { [weak clock] _ in
                    MainActor.assumeIsolated { clock?.pulse() }
                }
            } else if !newValue, let timeObserver {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
        }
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
/// time is rebuilt as it passes. Unless `following`, as where it cannot be
/// seen, the content runs only as the view around it does.
public struct PlayerBeat<Content: View>: View {
    private let clock: PlayerClock
    private let following: Bool
    private let content: () -> Content

    public init(clock: PlayerClock, following: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        (self.clock, self.following, self.content) = (clock, following, content)
    }

    public var body: some View {
        if following { _ = clock.beat }
        return content()
    }
}
