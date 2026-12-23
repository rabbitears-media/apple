import Foundation
import RabbitEarsAPI

/// What a tile shows over its flat color while its image loads, and for good when it has none.
public enum PlaceholderKind: String, CaseIterable, Sendable {
    case movie, show, album, artist, song, channel, video, playlist, station, collection, person

    /// A season and an episode show their show's.
    public init(itemKind: ItemKind) {
        switch itemKind {
        case .movie: self = .movie
        case .show, .season, .episode, .unknown: self = .show
        }
    }

    /// The icon drawn for it.
    public var icon: LucideIcon {
        switch self {
        case .movie: .film
        case .show: .tv
        case .album: .disc
        case .artist: .micVocal
        case .song: .eighthNote
        case .channel: .tvMinimalPlay
        case .video: .squarePlay
        case .playlist: .listMusic
        case .station: .radio
        case .collection: .layers
        case .person: .user
        }
    }
}
