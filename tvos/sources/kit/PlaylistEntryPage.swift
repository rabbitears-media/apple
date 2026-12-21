import RabbitEarsAPI

/// The page Select opens on a playlist's row, which the Play key plays the playlist from instead. Nil for a song,
/// a row of a kind this client does not know, or one without its id: none has a page, so Select plays it.
public enum PlaylistEntryPage: Hashable, Sendable {
    case item(UID)
    case album(UID)
    case artist(UID)
    case video(UID)
    case channel(UID)
    case collection(UID)

    public init?(_ entry: PlaylistEntry) {
        if entry.kind == .collection {
            guard let id = entry.collectionId else { return nil }
            self = .collection(id)
            return
        }
        guard let id = entry.itemId else { return nil }
        switch entry.kind {
        case .movie, .show, .season, .episode: self = .item(id)
        case .album: self = .album(id)
        case .artist: self = .artist(id)
        case .video: self = .video(id)
        case .channel: self = .channel(id)
        case .song, .collection, .unknown: return nil
        }
    }
}
