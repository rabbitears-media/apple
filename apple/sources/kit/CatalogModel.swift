import Foundation
import GRDB
import Observation
import RabbitEarsAPI

public typealias Person = Components.Schemas.Person
public typealias Credits = Components.Schemas.ItemCredits
public typealias Playability = Components.Schemas.Playability
public typealias Audience = Components.Schemas.Audience

extension Audience {
    public var title: String { rawValue.capitalized }
}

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

/// Loads the active profile's catalog and writes its watch state.
@MainActor
@Observable
public final class CatalogModel {
    public private(set) var catalog = Catalog()
    public private(set) var loaded = false
    /// Counts each finished `load`, so a view can follow the catalog reloading.
    public private(set) var revision = 0
    /// Counts the watch marks made here, a play's end among them, each once
    /// the catalog holds it, so a list holding watch states takes them at once.
    public private(set) var marks = 0
    public internal(set) var error: String?
    public let profileId: UID
    public let client: Client
    public let replica: Replica
    public let queue: ActionQueue
    /// Whether the profile leaves kids' content out of its browsing.
    public private(set) var hidingKids: Bool
    /// Counts loads, so only the latest one's answer lands.
    @ObservationIgnored private var loads = 0

    public init(client: Client, replica: Replica, queue: ActionQueue, profileId: UID, hidingKids: Bool = false) {
        self.client = client
        self.replica = replica
        self.queue = queue
        self.profileId = profileId
        self.hidingKids = hidingKids
    }

    /// Reads every movie, show, season and episode the profile browses, as
    /// the replica's views decide, and under Hide kids' content the kids'
    /// titles apart, for the Kids pill alone. Before the replica's first
    /// snapshot nothing is loaded.
    /// shortcut: the whole catalog is held in memory; read each view's rows
    /// from the replica once libraries reach tens of thousands of episodes.
    public func load() async {
        loads += 1
        let mine = loads
        do {
            let next = try await replica.read { [profileId] in try Self.catalog(profileId, $0) }
            guard mine == loads else { return }
            catalog = next
            error = nil
        } catch Replica.Failure.empty {
            return
        } catch {
            guard mine == loads else { return }
            self.error = AppError.from(error).localizedDescription
        }
        loaded = true
        revision += 1
    }

    private nonisolated static func catalog(_ profile: UID, _ db: Database) throws -> Catalog {
        let browsed = "i.id \(ReplicaRows.browsedBy)"
        var catalog = Catalog(
            items: try ReplicaRows.items(db, browsed, [profile], for: profile), watch: try watch(profile, db),
            members: try members(profile, db), editions: try editions(db))
        catalog.hold(
            try ReplicaRows.items(
                db,
                "i.id IN (SELECT item_id FROM kids_item) AND NOT \(browsed)"
                    + " AND i.id IN (SELECT item_id FROM profile_item_open WHERE account_id = ?)",
                [profile, profile], for: profile))
        return catalog
    }

    /// The profile's watch states of what it browses, as listWatchStates
    /// answers; with `items`, of those alone.
    private nonisolated static func watch(
        _ profile: UID, _ db: Database, items: Set<UID>? = nil
    ) throws -> [WatchState] {
        try Row.fetchAll(
            db,
            sql: items == nil
                ? """
                SELECT * FROM \(ReplicaRows.watchStateTable)
                WHERE account_id = ? AND item_id IN (SELECT item_id FROM profile_item WHERE account_id = ?)
                """ : namedWatchSQL,
            arguments: [profile, profile] + (items.map { [ReplicaRows.json(Array($0))] } ?? [])
        ).map(ReplicaRows.watchState)
    }

    /// Every movie's and episode's editions: their runtimes, and which is each title's default.
    nonisolated static func editions(_ db: Database) throws -> TitleEditions {
        var editions = TitleEditions()
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT e.id, e.item_id, \(ReplicaRows.runtime(ofEdition: "e.id")) AS runtime_ms,
                    e.id IS \(ActionQueue.defaultEdition("e.item_id")) AS is_default
                FROM edition e JOIN item i ON i.id = e.item_id WHERE i.kind IN ('movie', 'episode')
                """)
        for row in rows {
            if let runtime: Int64 = row["runtime_ms"] { editions.runtimes[row["id"]] = runtime }
            if row["is_default"] { editions.defaults[row["item_id"]] = row["id"] }
        }
        return editions
    }

    /// Each channel's videos and each video playlist's play-order rows the
    /// profile browses, in play order: what their watch steps count.
    nonisolated static func members(_ profile: UID, _ db: Database) throws -> [UID: [Item.ID]] {
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT v.parent_id AS owner, 0 AS seq, v.id AS item_id FROM item v
                WHERE v.kind = 'video' AND v.id IN (SELECT item_id FROM profile_item WHERE account_id = :me)
                UNION ALL
                SELECT r.playlist_id, r.seq, r.item_id
                FROM \(PlaylistRows.orderTable) r JOIN playlist p ON p.id = r.playlist_id
                WHERE p.kind <> 'music'
                    AND (p.owner_id = :me OR p.id IN (SELECT playlist_id FROM profile_playlist WHERE account_id = :me))
                    AND r.item_id IN (SELECT item_id FROM profile_item WHERE account_id = :me)
                ORDER BY owner, seq, item_id
                """, arguments: ["me": profile])
        var members: [UID: [Item.ID]] = [:]
        for row in rows { members[row["owner"], default: []].append(row["item_id"]) }
        return members
    }

    /// Correlated, so the view decides the named items alone, not the whole library.
    nonisolated static let namedWatchSQL = """
        SELECT * FROM \(ReplicaRows.watchStateTable) AS ws WHERE account_id = ?
            AND EXISTS (SELECT 1 FROM profile_item p WHERE p.account_id = ? AND p.item_id = ws.item_id)
            AND item_id IN (SELECT unhex(value, '-') FROM json_each(?))
        """

    /// Takes the profile's Hide setting as the server now has it, as after a change on another
    /// device: a different one reads the catalog again.
    public func profileChanged(_ profile: Account?) async {
        guard let profile, profile.id == profileId, (profile.hideKidsContent == true) != hidingKids else { return }
        hidingKids.toggle()
        await load()
    }

    /// Marks an item watched or unwatched; a show or season marks each episode, as a selection does.
    public func setWatched(_ watched: Bool, for item: Item) async {
        if item.kind == .show || item.kind == .season { return await setWatched(watched, for: [item]) }
        do {
            try await queue.putWatchState(watched, item: item.id, as: profileId)
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await heard(.watched([item.id], of: profileId))
        marks += 1
    }

    /// Takes a movie or episode out of progress, keeping whether it was watched.
    public func dismiss(_ item: Item) async {
        do {
            try await queue.dismissWatchState(item: item.id, as: profileId)
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await heard(.watched([item.id], of: profileId))
        marks += 1
    }

    /// Marks a selection; a show or season marks each episode.
    public func setWatched(_ watched: Bool, for items: [Item]) async {
        do {
            let marked = try await queue.putWatchStates(watched, items: items.map(\.id), as: profileId, in: replica)
            error = nil
            await heard(.watched(marked, of: profileId))
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
            // Some of the selection may have been marked before the failure.
            await heard(Replica.Change(group: .watched, scope: .all))
        }
        marks += 1
    }

    /// Marks whom a selection of movies and shows is for.
    public func setAudience(_ audience: Audience, for items: [Item]) async {
        do {
            try await queue.setAudiences(audience, for: items.map(\.id), as: profileId)
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await heard(Replica.Change(group: .library, scope: .all))
    }

    /// Takes the replica's watch state of a title after play, which holds
    /// the server's once caught up, since the server decides when a position
    /// counts as watched.
    public func refreshWatchState(_ id: Item.ID) async {
        let profile = profileId
        let state: WatchState?
        do {
            state = try await replica.read { db in
                try Row.fetchOne(db, sql: Self.openWatchSQL, arguments: [profile, id, profile]).map(
                    ReplicaRows.watchState)
            }
        } catch {
            return
        }
        // None, as after Mark as unwatched on another device.
        if let state { catalog.record(state) } else { catalog.forget(id) }
        marks += 1
    }

    /// Correlated as `namedWatchSQL` is.
    nonisolated static let openWatchSQL = """
        SELECT * FROM \(ReplicaRows.watchStateTable) AS ws WHERE account_id = ? AND item_id = ?
            AND EXISTS (SELECT 1 FROM profile_item_open p WHERE p.account_id = ? AND p.item_id = ws.item_id)
        """

    /// Tables of the library and the profiles that `load` reads nothing of.
    /// The occasions' are not among them: an occasion's page reads its
    /// titles again on `revision`.
    static let unread: Set<String> = [
        "track", "chapter", "holiday", "holiday_date", "holiday_color", "smart_list", "friend_request",
        "friend_request_in", "friend_request_decline", "profile_offer", "profile_offer_in", "profile_offer_decline",
        "home_row",
    ]

    /// Whether a commit changed what `load` reads of the library or the profiles.
    static func reads(_ change: Replica.Change) -> Bool {
        (change.group == .library || change.group == .household) && change.tables?.isSubset(of: unread) != true
    }

    /// Takes a batch of commits as one: a whole read for any that changed
    /// what `load` reads, else each group's changes as one.
    public func heard(_ batch: [Replica.Change]) async {
        guard !batch.contains(where: Self.reads) else { return await load() }
        for change in Replica.Change.merged(batch) { await heard(change) }
    }

    /// Takes what a commit to the replica changed: the watch states it
    /// names, all of them for everything, the channels' and playlists'
    /// titles when playlists changed, or the whole catalog when what it
    /// reads of the library or the profiles changed.
    public func heard(_ change: Replica.Change) async {
        switch change.group {
        case .library, .household: if Self.reads(change) { await load() }
        case .watched:
            let (profile, items) = (profileId, change.watchStates)
            if items?.isEmpty == true { return }
            guard let fresh = try? await replica.read({ try Self.watch(profile, $0, items: items) }) else { return }
            // In place, so the whole watch map is not copied.
            let kept = Set(fresh.map(\.itemId))
            for id in items ?? Set(catalog.watch.keys) where !kept.contains(id) { catalog.forget(id) }
            for state in fresh { catalog.record(state) }
        case .playlists:
            guard let members = try? await replica.read({ [profileId] in try Self.members(profileId, $0) })
            else { return }
            catalog.replaceMembers(members)
        case .stations, .favorites: break
        }
    }

    /// How play would go on this device now, from the same snapshot the player
    /// sends; nil when it cannot tell.
    public func playability(_ id: Item.ID, facts: DeviceFacts, server: ServerEndpoint) async -> Playability? {
        let snapshot = await server.snapshot(facts, checkedWith: client, maxBitrate: nil)
        return try? await client.checkPlayability(path: .init(itemId: id), body: .json(snapshot)).ok.body.json
    }

    /// The credits of an item the profile may see, as getItemCredits answers them.
    public func credits(_ id: Item.ID) async -> Credits? {
        (try? await replica.read { [profileId] db -> Credits? in
            guard
                try Bool.fetchOne(
                    db, sql: "SELECT 1 FROM item WHERE id = ? AND " + ReplicaRows.seen("id"),
                    arguments: [id, profileId]) == true
            else { return nil }
            var credits = Credits(cast: [], crew: [])
            for row in try Row.fetchAll(
                db,
                sql: """
                    SELECT c.person_id, p.name, p.profile_path, p.headshot_url, c.kind, c.character, c.job, c.department
                    FROM \(ReplicaRows.shownCredits) c JOIN person p ON p.id = c.person_id
                    WHERE c.item_id = ? ORDER BY c.kind, c.position
                    """, arguments: [id])
            {
                let text = { (column: String) in (row[column] as String?).flatMap { $0.isEmpty ? nil : $0 } }
                let credit = Components.Schemas.Credit(
                    personId: row["person_id"], name: row["name"], profilePath: text("profile_path"),
                    headshotUrl: text("headshot_url"),
                    character: text("character"), job: text("job"), department: text("department"))
                if row["kind"] == "cast" { credits.cast.append(credit) } else { credits.crew.append(credit) }
            }
            return credits
        }) ?? nil
    }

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
        result.channels = Array(try YouTubeRows.channels(db, profile, query: query).prefix(limit))
        result.videos = try YouTubeRows.videos(db, profile, .init(query: query, limit: limit)).0
        return result
    }

    /// Marks whom a movie or show is for; nil leaves it to the rating again.
    public func setAudience(_ audience: Audience?, for item: Item) async {
        do {
            try await queue.setAudience(audience, for: item.id, as: profileId)
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
        await heard(Replica.Change(group: .library, scope: .all))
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
