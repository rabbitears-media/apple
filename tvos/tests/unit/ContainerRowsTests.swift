import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A playlist page's controls read its play order: the rows that play, their titles, the marked entry.
final class ContainerRowsTests: XCTestCase {
    private let rows = [
        Fixtures.decode(Fixtures.row(entry: 1, item: 20, kind: "movie"), as: PlayOrderRow.self),
        Fixtures.decode(Fixtures.row(entry: 2, song: 30), as: PlayOrderRow.self),
        Fixtures.decode(
            #"{"entryId":"\#(UID.n(3))","itemId":"\#(UID.n(70))","kind":"video","#
                + #""video":\#(Fixtures.video(70, "Gears", watched: true))}"#, as: PlayOrderRow.self),
        Fixtures.decode(Fixtures.row(entry: 4, item: 22, kind: "movie"), as: PlayOrderRow.self),
    ]

    func testOnlyRowsWithATitleOrVideoPlayInOrder() {
        let order = PlayOrderRows(rows)
        XCTAssertEqual(order.ids, [20, 70, 22])
        XCTAssertEqual(order.titles, ["Item \(UID.n(20))", "Gears", "Item \(UID.n(22))"])
        XCTAssertEqual(order.items.map(\.id), [20, 70, 22])
    }

    func testTheMarkerSitsOnTheEntryOfTheCurrentRow() {
        let order = PlayOrderRows(rows)
        XCTAssertEqual(order.entry(at: 1), 3, "the song row does not count")
        XCTAssertEqual(order.entry(at: 2), 4)
        XCTAssertNil(order.entry(at: 3))
        XCTAssertNil(order.entry(at: nil))
    }
}
