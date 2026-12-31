import Foundation
import RabbitEarsAPI

/// What the video player is asked to play.
public struct PlayRequest: Identifiable {
    public var id: UUID
    public let item: Item
    public var audioTrackId: UID?
    /// Nil plays the default edition.
    public var editionId: UID?
    public var positionMs: Int64?
    public var together: WatchTogetherModel?
    /// The movies or tv playlist this is a row of; its end plays the next row.
    public var queue: VideoQueue?
    /// Played from Search: nothing follows it, neither Next episode nor Up Next.
    public var alone = false

    public init(
        id: UUID = UUID(), item: Item, audioTrackId: UID? = nil, editionId: UID? = nil, positionMs: Int64? = nil,
        together: WatchTogetherModel? = nil, queue: VideoQueue? = nil, alone: Bool = false
    ) {
        self.id = id
        self.item = item
        self.audioTrackId = audioTrackId
        self.editionId = editionId
        self.positionMs = positionMs
        self.together = together
        self.queue = queue
        self.alone = alone
    }
}

extension PlayRequest {
    /// What the player's Next episode plays; nil from Search, and in a Shuffle, whose Next is its own.
    public func nextEpisode(in catalog: Catalog) -> Item? {
        alone || queue?.isShuffle == true ? nil : catalog.nextEpisode(after: item)
    }
}

/// Each app's navigation model, which presents the player for `playing`.
@MainActor
public protocol VideoBrowser: AnyObject {
    var playing: PlayRequest? { get set }
}

extension VideoBrowser {
    /// The player up already watches the title together; the details page
    /// behind it, hearing of the same Watch together, starts no second one.
    public func watchesTogether(_ itemId: Item.ID) -> Bool {
        playing?.together != nil && playing?.item.id == itemId
    }

    /// Plays a movie or episode; a show or season plays its resume target.
    /// Without `edition` it resumes the edition the position belongs to; `alone`, from Search, plays it with
    /// nothing after.
    public func play(
        _ item: Item, in catalog: Catalog, audioTrackId: UID? = nil, edition: UID?? = .none,
        from positionMs: Int64? = nil, together: WatchTogetherModel? = nil, alone: Bool = false
    ) {
        let target = item.kind == .show || item.kind == .season ? catalog.resumeTarget(for: item.id) : item
        guard let target, together == nil || !watchesTogether(target.id) else { return }
        playing = PlayRequest(
            item: target, audioTrackId: audioTrackId,
            editionId: Editions.started(edition, item: target.id, in: catalog, together: together != nil),
            positionMs: positionMs, together: together, alone: alone)
    }

    /// Plays a YouTube video, which the player knows as a movie.
    public func play(
        _ video: YouTubeVideo, from positionMs: Int64? = nil, together: WatchTogetherModel? = nil, alone: Bool = false
    ) {
        guard together == nil || !watchesTogether(video.id) else { return }
        playing = PlayRequest(item: Item(video: video), positionMs: positionMs, together: together, alone: alone)
    }

    /// Plays a playlist's or collection's row in its queue, resuming it unless `positionMs` says where.
    public func play(_ queue: VideoQueue, from positionMs: Int64? = nil) {
        playing = PlayRequest(item: queue.current, editionId: queue.editionId, positionMs: positionMs, queue: queue)
    }
}
