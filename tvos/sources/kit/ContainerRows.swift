import Foundation
import RabbitEarsAPI

/// A playlist's play order as its page plays it: the rows with a title or video, in order, as `VideoQueue` keeps them.
public struct PlayOrderRows: Sendable {
    public let rows: [PlayOrderRow]

    public init(_ rows: [PlayOrderRow]) { self.rows = rows.filter { $0.item != nil || $0.video != nil } }

    /// What `CatalogModel.place(in:items:)` reads the place against.
    public var ids: [UID] { rows.map(\.itemId) }

    /// What `ContainerPlay` names in its span.
    public var titles: [String] { rows.map { $0.item.map(Catalog.title) ?? $0.video?.title ?? "" } }

    /// What Watched marks.
    public var items: [Item] { rows.compactMap { $0.item ?? $0.video.map(Item.init(video:)) } }

    /// The entry the current-row marker sits on.
    public func entry(at index: Int?) -> UID? {
        guard let index, rows.indices.contains(index) else { return nil }
        return rows[index].entryId
    }
}
