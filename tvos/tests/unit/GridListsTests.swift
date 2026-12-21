import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class GridListsTests: XCTestCase {
    private var lists: GridLists!
    private var sorts = 0

    override func setUp() async throws {
        lists = GridLists()
    }

    func testAGridDrawnAgainKeepsItsListUntilWhatOrdersItChanges() {
        let key = Self.key()
        XCTAssertEqual(list(.movie, key), ["sorted 1"])
        XCTAssertEqual(list(.movie, key), ["sorted 1"])
        XCTAssertEqual(sorts, 1, "the same catalog, sort and filters sorted again")

        var changed = key
        changed.revision += 1
        XCTAssertEqual(list(.movie, changed), ["sorted 2"], "a reloaded catalog kept the old list")
        changed.sort = .title
        XCTAssertEqual(list(.movie, changed), ["sorted 3"])
        changed.reversed = true
        XCTAssertEqual(list(.movie, changed), ["sorted 4"])
        changed.filters.on = [.favorites]
        XCTAssertEqual(list(.movie, changed), ["sorted 5"])
        changed.favorites = [.n(9)]
        XCTAssertEqual(list(.movie, changed), ["sorted 6"])
        changed.watch = [:]
        XCTAssertEqual(list(.movie, changed), ["sorted 7"], "a list following watch state ignored it")
    }

    func testMoviesAndTVKeepTheirOwnLists() {
        let key = Self.key()
        XCTAssertEqual(list(.movie, key), ["sorted 1"])
        XCTAssertEqual(list(.show, key), ["sorted 2"])
        XCTAssertEqual(list(.movie, key), ["sorted 1"], "TV's list replaced Movies'")
        XCTAssertEqual(sorts, 2)
    }

    /// The titles' names stand for the list made, numbered by the sort that made it.
    private func list(_ kind: ItemKind, _ key: GridLists.Key) -> [String] {
        lists.items(kind, key) {
            sorts += 1
            return [Self.item("sorted \(sorts)")]
        }
        .map(Catalog.title)
    }

    private static func key() -> GridLists.Key {
        .init(revision: 1, sort: .recentlyAdded, reversed: false, filters: .init(), favorites: [], watch: nil)
    }

    private static func item(_ title: String) -> Item {
        Fixtures.decode(Fixtures.item(20, "movie", title), as: Item.self)
    }
}
