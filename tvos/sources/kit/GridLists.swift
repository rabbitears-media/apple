import Foundation
import RabbitEarsAPI

/// Movies' and TV's titles as last sorted and filtered, so a grid drawn again
/// sorts the catalog again only once what decides its order has changed.
@MainActor
public final class GridLists {
    /// Everything a grid's titles follow: the catalog's load, the sort and
    /// filters, the favorites, and the watch states held while the list follows
    /// them (nil while it does not, as its order and members then ignore them).
    public struct Key: Equatable {
        public var revision: Int
        public var sort: LibrarySort
        public var reversed: Bool
        public var filters: ListFilters
        public var favorites: Set<UID>
        public var watch: [Item.ID: WatchState]?

        public init(
            revision: Int, sort: LibrarySort, reversed: Bool, filters: ListFilters, favorites: Set<UID>,
            watch: [Item.ID: WatchState]?
        ) {
            (self.revision, self.sort, self.reversed, self.filters) = (revision, sort, reversed, filters)
            (self.favorites, self.watch) = (favorites, watch)
        }
    }

    private var kept: [ItemKind: (key: Key, items: [Item])] = [:]

    public init() {}

    /// The kept list for `kind` while `key` matches the one it was made for; else `make`'s, kept in its place.
    public func items(_ kind: ItemKind, _ key: Key, make: () -> [Item]) -> [Item] {
        if let kept = kept[kind], kept.key == key { return kept.items }
        let items = make()
        kept[kind] = (key, items)
        return items
    }
}
