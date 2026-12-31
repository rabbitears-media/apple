import Foundation
import GRDB
import RabbitEarsAPI

public typealias SearchResult = Components.Schemas.SearchResult

/// How long a search waits for typing to pause before it asks.
public let searchDebounce = Duration.milliseconds(300)

/// Search's sections in the order shown, the most specific kind first; each
/// shows only when it found something.
public enum SearchSection: CaseIterable, Sendable {
    case movies, tv, songs, albums, artists, videos, channels, people

    public var title: String {
        switch self {
        case .movies: "Movies"
        case .tv: "TV"
        case .songs: "Songs"
        case .albums: "Albums"
        case .artists: "Artists"
        case .videos: "Videos"
        case .channels: "Channels"
        case .people: "People"
        }
    }
}

extension SearchResult {
    public static let empty = SearchResult(
        movies: [], shows: [], episodes: [], people: [], artists: [], albums: [], songs: [], channels: [], videos: [])

    public var tv: [Item] { episodes + shows }

    public var sections: [SearchSection] {
        SearchSection.allCases.filter { section in
            switch section {
            case .movies: !movies.isEmpty
            case .tv: !tv.isEmpty
            case .people: !people.isEmpty
            case .artists: !artists.isEmpty
            case .albums: !albums.isEmpty
            case .songs: !songs.isEmpty
            case .channels: !channels.isEmpty
            case .videos: !videos.isEmpty
            }
        }
    }
}

extension CatalogModel {
    /// Everything matching the query across every library, as the server
    /// filters it for the profile; nil when the replica could not be read.
    public func search(_ query: String, limit: Int = 20) async -> SearchResult? {
        let query = String(query.trimmingCharacters(in: .whitespaces).prefix(200))
        guard !query.isEmpty else { return .empty }
        let profile = profileId
        return try? await replica.read { try Self.search(query, limit, profile, $0) }
    }

    /// Movies, shows, episodes and people as the server's search finds
    /// them for the profile's browsing, each list best first.
    private nonisolated static func search(
        _ query: String, _ limit: Int, _ profile: UID, _ db: Database
    ) throws -> SearchResult {
        // Only the first `limit` of each kind are built.
        let ids = try UID.fetchAll(
            db,
            sql: """
                SELECT id FROM (
                    SELECT i.id, ROW_NUMBER() OVER (PARTITION BY i.kind ORDER BY \(ReplicaSearch.itemOrder)) AS n
                    FROM item i LEFT JOIN shown_metadata s ON s.item_id = i.id
                    WHERE \(ReplicaSearch.item(matching: query))
                        AND i.id IN (SELECT item_id FROM profile_item WHERE account_id = ?))
                WHERE n <= ? ORDER BY n
                """, arguments: [profile, limit] + ReplicaSearch.arguments(query))
        let items = Dictionary(
            uniqueKeysWithValues: try ReplicaRows.items(
                db, "i.id IN (SELECT unhex(value, '-') FROM json_each(?))", [ReplicaRows.json(ids)], for: profile
            ).map { ($0.id, $0) })
        let found = ids.compactMap { items[$0] }
        let kind = { (kind: ItemKind) in found.filter { $0.kind == kind } }
        var result = SearchResult.empty
        (result.movies, result.shows, result.episodes) = (kind(.movie), kind(.show), kind(.episode))
        result.people = try Row.fetchAll(
            db,
            sql: Self.peopleSQL + " AND \(ReplicaSearch.person(matching: query))"
                + " ORDER BY \(ReplicaSearch.personOrder) LIMIT ?",
            arguments: [profile, limit] + ReplicaSearch.arguments(query)
        ).map(ReplicaRows.person)
        let music = MusicRows.Filter(query: query, limit: limit)
        result.artists = try MusicRows.artists(db, profile, music).0
        result.albums = try MusicRows.albums(db, profile, music).0
        result.songs = try MusicRows.songs(db, profile, music).0
        result.channels = try YouTubeRows.channels(db, profile, query: query, limit: limit)
        result.videos = try YouTubeRows.videos(db, profile, .init(query: query, limit: limit)).0
        return result
    }

    /// People the profile browses, over `person p`; it binds the profile.
    /// As the server's person.seen: an adult meets whom TMDB names, anyone
    /// those credited on what they browse.
    private nonisolated static let peopleSQL = """
        SELECT p.id, p.name, p.tmdb_id, p.profile_path, p.headshot_url FROM person p
            JOIN profile_audience a ON a.account_id = ?
        WHERE (a.browse_mode = 0 AND (p.tmdb_id IS NULL OR \(ReplicaRows.usesRemote))
            OR EXISTS (SELECT 1 FROM \(ReplicaRows.shownCredits) c JOIN profile_item v ON v.item_id = c.item_id
                AND v.account_id = a.account_id WHERE c.person_id = p.id))
        """

    /// The person and the titles crediting them that the profile browses, by title.
    public func person(_ id: Person.ID) async -> (Person, [Item])? {
        (try? await replica.read { [profileId] db -> (Person, [Item])? in
            guard let person = try Row.fetchOne(db, sql: Self.peopleSQL + " AND p.id = ?", arguments: [profileId, id])
            else { return nil }
            let items = try ReplicaRows.items(
                db,
                "EXISTS (SELECT 1 FROM \(ReplicaRows.shownCredits) c WHERE c.item_id = i.id AND c.person_id = ?)"
                    + " AND \(ReplicaRows.browsed("i.id")) ORDER BY \(ReplicaRows.titleOrder)", [id, profileId],
                for: profileId)
            return (ReplicaRows.person(person), items)
        }) ?? nil
    }
}
