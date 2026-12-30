import Foundation
import GRDB
import RabbitEarsAPI

extension Replica {
    /// The replica's tables by the group a change to them names; a table
    /// may be in more than one, and one in none moves no group.
    static let groups: [Group: [String]] = [
        .library: [
            "library", "item", "item_metadata", "item_genre", "genre", "person", "credit", "item_keyword", "edition",
            "edition_file", "media_file", "track", "chapter", "occasion", "occasion_keyword", "occasion_item",
            "occasion_exclusion", "occasion_phrase", "server_info", "collection", "collection_movie", "account_allow",
            "holiday", "holiday_date", "holiday_color", "smart_list", "shown_metadata", "shown_genre", "shown_credit",
            "shown_keyword",
        ],
        .watched: ["watch_state", "playlist_progress", "collection_progress"],
        .playlists: [
            "playlist", "playlist_entry", "playlist_share", "playlist_household_share", "cover", "smart_list",
        ],
        .stations: ["station", "station_day", "station_time", "station_program", "station_loop", "cover"],
        .household: [
            "household", "account", "account_card", "household_member", "adult_link", "profile_offer", "friendship",
            "friend_request", "friend_request_in", "friend_request_decline", "profile_offer_in",
            "profile_offer_decline", "home_row",
        ],
        .favorites: ["favorite", "favorite_playlist", "favorite_collection"],
    ]

    /// Tables whose rows are each one profile's, its id first in their key.
    static let profileRows: Set<String> = [
        "watch_state", "playlist_progress", "collection_progress", "favorite", "favorite_playlist",
        "favorite_collection", "account_allow", "home_row",
    ]

    /// A row's primary key as the replica stores it, its parts in key order:
    /// an id as its 16 bytes, so a key a page writes and one an action
    /// touches compare equal.
    public typealias Key = [DatabaseValue]

    /// How much of a group one commit changed.
    public enum Scope: Sendable, Equatable {
        /// Everything, as on a new replica or another profile shown.
        case all
        /// These rows by table and whole primary key, deleted ones among them.
        case rows([String: Set<Key>])
    }

    /// What one commit changed in one group.
    public struct Change: Sendable, Equatable {
        public let group: Group
        public let scope: Scope

        public init(group: Group, scope: Scope) {
            (self.group, self.scope) = (group, scope)
        }
    }

    /// What a write changed, which every writer answers with; `changes`
    /// carries it once the write commits, and nothing of it on rollback.
    public struct Changes: Sendable, Equatable {
        private(set) var rows: [String: Set<Key>] = [:]
        private(set) var whole: Set<Group> = []

        /// A write to no table a group names, as one to the queue alone.
        public static let none = Changes()

        static let everything = Changes(whole: Set(Group.allCases))

        static func whole(_ group: Group) -> Changes { Changes(whole: [group]) }

        mutating func insert(_ key: Key, in table: String) { rows[table, default: []].insert(key) }

        /// A change for each group it names, in `Group` order; none for a write that changed nothing.
        var perGroup: [Change] {
            Group.allCases.compactMap { group in
                if whole.contains(group) { return Change(group: group, scope: .all) }
                let tables = Replica.groups[group] ?? []
                let named = rows.filter { tables.contains($0.key) && !$0.value.isEmpty }
                return named.isEmpty ? nil : Change(group: group, scope: .rows(named))
            }
        }
    }
}

extension Replica.Change {
    /// The watch states of these items of `profile`.
    public static func watched(_ items: [UID], of profile: UID) -> Self {
        .init(group: .watched, scope: .rows(["watch_state": Set(items.map { [profile, $0].map(\.databaseValue) })]))
    }

    /// The items whose watch state, and the playlists and collections whose
    /// place, a watch change names; nil for everything.
    public var ids: Set<UID>? {
        guard case .rows(let rows) = scope else { return nil }
        return Set(rows.values.flatMap { $0.compactMap(Self.second) })
    }

    /// The items whose watch state it names; nil for everything.
    public var watchStates: Set<UID>? {
        guard case .rows(let rows) = scope else { return nil }
        return Set((rows["watch_state"] ?? []).compactMap(Self.second))
    }

    /// `changes` as one change a group, in `Group` order: of everything when any of its changes is.
    static func merged(_ changes: [Self]) -> [Self] {
        Replica.Group.allCases.compactMap { group in
            let scopes = changes.filter { $0.group == group }.map(\.scope)
            guard !scopes.isEmpty else { return nil }
            var rows: [String: Set<Replica.Key>] = [:]
            for case .rows(let named) in scopes { rows.merge(named) { $0.union($1) } }
            return Self(group: group, scope: scopes.contains(.all) ? .all : .rows(rows))
        }
    }

    /// The tables it names rows of; nil for everything.
    var tables: Set<String>? {
        guard case .rows(let rows) = scope else { return nil }
        return Set(rows.keys)
    }

    /// The change as `profile` hears it: a key of another profile in a
    /// table of `profileRows` left out, and nil when none is left. With no
    /// profile active, no such key is heard.
    func heard(by profile: UID?) -> Self? {
        guard case .rows(let rows) = scope else { return self }
        let own = profile?.databaseValue
        let kept = rows.reduce(into: [String: Set<Replica.Key>]()) { kept, row in
            let keys =
                Replica.profileRows.contains(row.key) ? row.value.filter { own != nil && $0.first == own } : row.value
            if !keys.isEmpty { kept[row.key] = keys }
        }
        return kept.isEmpty ? nil : .init(group: group, scope: .rows(kept))
    }

    /// The id after the profile in a watch-group key: the item, playlist or collection.
    private static func second(_ key: Replica.Key) -> UID? {
        key.count > 1 ? UID.fromDatabaseValue(key[1]) : nil
    }
}
