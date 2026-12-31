import Foundation
import RabbitEarsAPI

/// Movies' and TV's titles as last sorted and filtered, so a grid drawn
/// again reads the catalog again only once what decides its titles has changed.
@MainActor
public final class GridLists {
    /// Everything a grid's titles follow: the catalog's load, the sort and
    /// filters, the favorites, the titles on this device while Downloaded is
    /// on, and the watch states held while the list follows them (nil while it
    /// does not, as its order and members then ignore them).
    public struct Key: Equatable {
        public var revision: Int
        public var sort: LibrarySort
        public var reversed: Bool
        public var filters: ListFilters
        public var favorites: Set<UID>
        public var watch: [Item.ID: WatchState]?
        public var onDevice: Set<Item.ID>?

        public init(
            revision: Int, sort: LibrarySort, reversed: Bool, filters: ListFilters, favorites: Set<UID>,
            watch: [Item.ID: WatchState]?, onDevice: Set<Item.ID>? = nil
        ) {
            (self.revision, self.sort, self.reversed, self.filters) = (revision, sort, reversed, filters)
            (self.favorites, self.watch, self.onDevice) = (favorites, watch, onDevice)
        }
    }

    /// A grid's titles, the genres its filter offers, and how many titles of
    /// its kind there are before any filter.
    public struct Titles {
        public let items: [Item]
        public let genres: [Genre]
        public let total: Int
    }

    private var kept: [ItemKind: (key: Key, titles: Titles)] = [:]

    public init() {}

    /// The kept titles for `kind` while `key` matches the one they were made
    /// for; else `catalog`'s, kept in their place.
    public func titles(_ kind: ItemKind, _ key: Key, of catalog: Catalog) -> Titles {
        if let kept = kept[kind], kept.key == key { return kept.titles }
        let filters = key.filters
        let titles = Titles(
            items: catalog.holding(key.watch).grid(
                kind, filters: filters.on, sort: key.sort, reversed: key.reversed, genre: filters.pick,
                audience: filters.audience, favorites: key.favorites, onDevice: key.onDevice),
            genres: catalog.genres(kind), total: catalog.total(kind, kids: filters.audience == .kids))
        kept[kind] = (key, titles)
        return titles
    }
}
