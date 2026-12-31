import Foundation
import RabbitEarsAPI

/// A video's skip amounts, as the lock screen and an AirPlay receiver's remote offer them.
public struct VideoTransport: Equatable, Sendable {
    public let back: SkipSeconds
    public let forward: SkipSeconds

    public init(back: SkipSeconds, forward: SkipSeconds) {
        (self.back, self.forward) = (back, forward)
    }

    /// Plays or pauses through `toggle`, so Watch Together hears it as it
    /// hears the player's own button; play and pause that change nothing do nothing.
    static func perform(
        _ command: RemoteCommand, paused: Bool, toggle: () -> Void, seek: (Int64) -> Void, skip: (Double) -> Void
    ) {
        switch command {
        case .play where paused, .pause where !paused, .toggle: toggle()
        case .seek(let ms): seek(ms)
        case .skip(let seconds): skip(seconds)
        default: break
        }
    }
}

extension VideoTransport {
    /// A buffering video shows as paused, so the lock screen's clock waits with the picture.
    @MainActor
    public func nowPlaying(
        title: String, subtitle: String?, itemId: UID, durationMs: Int64?, output: any VideoOutput
    ) -> NowPlayingInfo {
        NowPlayingInfo(
            title: title, artist: subtitle ?? "", album: "", artworkItemId: itemId, durationMs: durationMs,
            elapsedMs: output.positionMs, playing: !output.isPaused && !output.isBuffering, shuffled: false,
            repeatMode: .off, stopOnly: false, video: self)
    }

    /// `request`'s title as the player names it from `catalog`.
    @MainActor
    public func nowPlaying(_ request: PlayRequest, in catalog: Catalog, output: any VideoOutput) -> NowPlayingInfo {
        nowPlaying(
            title: catalog.playerTitle(request.item, edition: request.queue?.editionName),
            subtitle: Catalog.playerSubtitle(request.item), itemId: request.item.id, durationMs: output.durationMs,
            output: output)
    }
}

extension NowPlayingCenter {
    /// Takes the system's transport for a video player and publishes it
    /// as it changes until the calling task is cancelled. The music player
    /// leaves it to the video whether it detaches before or after, and takes
    /// it back once the player closes, so nothing is cleared here.
    /// The commands go to the player's own `toggle`, `seek` and `skip`.
    public func showVideo(
        _ info: @escaping () -> NowPlayingInfo, output: any VideoOutput, toggle: @escaping () -> Void,
        seek: @escaping (Int64) -> Void, skip: @escaping (Double) -> Void
    ) async {
        onCommand = { [weak output] command in
            guard let output else { return }
            VideoTransport.perform(command, paused: output.isPaused, toggle: toggle, seek: seek, skip: skip)
        }
        commandOwner = nil
        await keepShowing(info)
    }

    /// Looks at `info` each second and shows it where the system does not show it already.
    private func keepShowing(_ info: () -> NowPlayingInfo?) async {
        var sent: (info: NowPlayingInfo?, at: ContinuousClock.Instant)?
        while !Task.isCancelled {
            let next = info()
            if sent.map({ !NowPlayingInfo.shows(next, sent: $0.info, after: .now - $0.at) }) ?? true {
                show(next)
                sent = (next, .now)
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

extension VideoTransport {
    /// What a video station has on, by its clock; nil off the air.
    @MainActor
    public func station(_ station: Station, at now: Date) -> NowPlayingInfo? {
        guard let program = station.onAir.now else { return nil }
        return NowPlayingInfo(
            title: StationText.title(program), artist: station.name, album: "", artworkItemId: program.itemId,
            durationMs: program.durationMs,
            elapsedMs: Int64((StationText.progress(program, at: now).elapsed * 1000).rounded()), playing: true,
            shuffled: false, repeatMode: .off, stopOnly: true, video: self)
    }
}

extension NowPlayingCenter {
    /// As `showVideo`, for a station, which takes only stop: play and pause cannot stop the station's clock, so
    /// they call `wake`, as the remote's Play/Pause in its player does.
    public func showStation(
        _ info: @escaping () -> NowPlayingInfo?, stop: @escaping () -> Void, wake: @escaping () -> Void = {}
    ) async {
        onCommand = { command in
            switch command {
            case .stop: stop()
            case .play, .pause, .toggle: wake()
            default: break
            }
        }
        commandOwner = nil
        await keepShowing(info)
    }
}
