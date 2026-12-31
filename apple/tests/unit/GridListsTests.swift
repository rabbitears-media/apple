import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class GridListsTests: XCTestCase {
    private var lists: GridLists!

    override func setUp() async throws {
        lists = GridLists()
    }

    func testAGridDrawnAgainKeepsItsTitlesUntilWhatDecidesThemChanges() {
        let key = Self.key()
        XCTAssertEqual(titles(.movie, key, ["Dune"]), ["Dune"])
        XCTAssertEqual(titles(.movie, key, ["Dune", "Arrival"]), ["Dune"], "the same key read the catalog again")

        var changed = key
        changed.revision += 1
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), ["Dune", "Arrival"], "a reload kept the old")
        changed.sort = .title
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), ["Arrival", "Dune"])
        changed.reversed = true
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), ["Dune", "Arrival"])
        changed.filters.on = [.favorites]
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), [])
        changed.favorites = [Self.id("Arrival")]
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), ["Arrival"])
        changed.filters.on = []
        changed.onDevice = [Self.id("Dune")]
        XCTAssertEqual(titles(.movie, changed, ["Dune", "Arrival"]), ["Dune"], "Downloaded kept the whole list")
        changed.watch = [:]
        XCTAssertEqual(titles(.movie, changed, ["Arrival"]), [], "a list following watch state ignored it")
    }

    func testTheGenresAndTotalComeWithTheTitles() {
        var key = Self.key()
        key.filters.pick = 878
        let titles = lists.titles(.movie, key, of: Self.catalog(["Dune", "Arrival"]))
        XCTAssertEqual(titles.items.map(Catalog.title), ["Dune"])
        XCTAssertEqual(titles.genres.map(\.name), ["Science Fiction"])
        XCTAssertEqual(titles.total, 2)
    }

    func testMoviesAndTVKeepTheirOwnTitles() {
        let key = Self.key()
        XCTAssertEqual(titles(.movie, key, ["Dune"]), ["Dune"])
        XCTAssertEqual(titles(.show, key, ["Dune"]), [])
        XCTAssertEqual(titles(.movie, key, []), ["Dune"], "TV's titles replaced Movies'")
    }

    /// The titles' names, as read from a catalog of the movies `names` with `key`.
    private func titles(_ kind: ItemKind, _ key: GridLists.Key, _ names: [String]) -> [String] {
        lists.titles(kind, key, of: Self.catalog(names)).items.map(Catalog.title)
    }

    private static func key() -> GridLists.Key {
        .init(revision: 1, sort: .recentlyAdded, reversed: false, filters: .init(), favorites: [], watch: nil)
    }

    private static let movies = [
        "Dune": Fixtures.item(
            20, "movie", "Dune", added: "2026-04-01T00:00:00Z", genres: [(878, "Science Fiction")]),
        "Arrival": Fixtures.item(21, "movie", "Arrival", added: "2026-02-01T00:00:00Z"),
    ]

    private static func id(_ name: String) -> UID { name == "Dune" ? 20 : 21 }

    private static func catalog(_ names: [String]) -> Catalog {
        Catalog(items: names.map { Fixtures.decode(movies[$0]!, as: Item.self) })
    }
}
