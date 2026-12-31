import Foundation
import RabbitEarsAPI

/// How much of a title or container the profile has watched, in steps of 5 percent: 0 is unwatched, 100
/// watched, and anything started but unfinished 5 through 95.
public struct WatchStep: Hashable, Sendable {
    public let percent: Int

    public static let unwatched = WatchStep(0)
    public static let watched = WatchStep(100)

    private init(_ percent: Int) { self.percent = percent }

    /// A movie, episode or video. Watched outranks a position left by a rewatch; started with no known
    /// length, it reads as just begun.
    public static func title(watched: Bool, positionMs: Int64, durationMs: Int64?) -> WatchStep {
        if watched { return .watched }
        guard positionMs > 0 else { return .unwatched }
        guard let durationMs, durationMs > 0 else { return started(0, of: 1) }
        return started(positionMs, of: durationMs)
    }

    /// A show, season, collection, channel or playlist of `total` titles the profile may see, `watched` of
    /// them watched; `started` when any has a resume position. One with nothing to watch is watched.
    public static func container(total: Int, watched: Int, started: Bool) -> WatchStep {
        if total <= 0 || watched >= total { return .watched }
        if watched <= 0 && !started { return .unwatched }
        return Self.started(Int64(max(watched, 0)), of: Int64(total))
    }

    /// `part` of `whole` rounded up to the next 5 percent, held within 5 through 95 so a started title
    /// never reads as untouched or finished.
    private static func started(_ part: Int64, of whole: Int64) -> WatchStep {
        let twentieths = (part * 20 + whole - 1) / whole
        return WatchStep(Int(min(19, max(1, twentieths))) * 5)
    }
}

extension WatchStep {
    public var isWatched: Bool { percent == 100 }

    /// Started and not yet finished.
    public var isPartial: Bool { percent > 0 && percent < 100 }

    /// The 5 through 95 percent marks in order: a ring holding the share left to watch.
    static let pies: [LucideIcon] = [
        .circlePie5, .circlePie10, .circlePie15, .circlePie20, .circlePie25, .circlePie30, .circlePie35,
        .circlePie40, .circlePie45, .circlePie50, .circlePie55, .circlePie60, .circlePie65, .circlePie70,
        .circlePie75, .circlePie80, .circlePie85, .circlePie90, .circlePie95,
    ]

    /// A disc while unwatched, a ring once watched, and between them the ring with what is left filled.
    public var icon: LucideIcon {
        switch percent {
        case 0: .circleFilled
        case 100: .circle
        default: Self.pies[percent / 5 - 1]
        }
    }

    /// Amber until watched; a watched mark takes the color around it, as an unset star does.
    public var tinted: Bool { !isWatched }

    /// The corner mark of a tile or row; nil once watched, which has none.
    public var dotIcon: LucideIcon? { isWatched ? nil : icon }

    public var dotLabel: String? {
        switch percent {
        case 0: "Unwatched"
        case 100: nil
        default: "\(percent)% watched"
        }
    }

    public var buttonLabel: String { isWatched ? "Mark as Unwatched" : "Mark as Watched" }

    /// What the toggle sets: watched from any unfinished step, unwatched from watched.
    public var toggled: Bool { !isWatched }
}

extension Catalog {
    /// A show or season by its episodes; any other item by its own watch state and the runtime the server
    /// steps it by.
    public func watchStep(_ id: Item.ID) -> WatchStep {
        guard let item = item(id) else { return .watched }
        if item.kind == .show || item.kind == .season {
            return watchStep(ofTitles: episodes(under: id).map(\.id))
        }
        return WatchStep.title(
            watched: isWatched(id), positionMs: watch[id]?.positionMs ?? 0, durationMs: stepDurationMs(id))
    }

    /// A container by the titles in it the profile may see, a title listed twice counted twice.
    public func watchStep(ofTitles ids: [Item.ID]) -> WatchStep {
        WatchStep.container(
            total: ids.count, watched: ids.count { isWatched($0) }, started: ids.contains { isInProgress($0) })
    }

    /// A channel by its videos the profile may see.
    public func watchStep(channel id: UID) -> WatchStep { watchStep(ofTitles: members(of: id)) }

    /// Whether the channel's Play resumes, as `ChannelDetail.resumes` reads it: one of its videos has a position.
    public func resumes(channel id: UID) -> Bool { members(of: id).contains(where: isInProgress) }

    /// A movies, tv or YouTube playlist by its play order's rows the profile may see; nil for music.
    public func watchStep(_ playlist: Playlist) -> WatchStep? {
        playlist.kind == .music ? nil : watchStep(ofTitles: members(of: playlist.id))
    }
}

extension Catalog {
    /// A playlist row's mark: a movie, show, season or episode by the catalog, a video by its own state, a
    /// channel by its videos; nil for a song, album, artist or collection row, which carry none.
    public func watchStep(_ entry: PlaylistEntry) -> WatchStep? {
        if let video = entry.video { return video.watchStep }
        if let channel = entry.channel { return watchStep(channel: channel.id) }
        guard let id = entry.itemId, let kind = item(id)?.kind, [.movie, .show, .season, .episode].contains(kind)
        else { return nil }
        return watchStep(id)
    }
}

extension YouTubeVideo {
    public var watchStep: WatchStep {
        WatchStep.title(watched: watched, positionMs: positionMs, durationMs: durationMs)
    }
}
