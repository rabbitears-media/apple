import Foundation
import RabbitEarsAPI

extension PlaylistsModel {
    /// The playlist as the video player plays it, from row `index`, or from `item`'s first row when the row
    /// there plays something else; nil for music, or when nothing there plays.
    public func queue(_ playlist: Playlist, at index: Int, item: UID? = nil) async -> VideoQueue? {
        guard playlist.kind != .music, let rows = await playOrder(of: playlist.id),
            let queue = VideoQueue(rows, start: 0, playlistId: playlist.id, name: playlist.name)
        else { return nil }
        return queue.at(VideoQueue.row(index, item: item, in: queue.items)) ?? queue
    }
}

extension CollectionsModel {
    /// The collection's movies as the video player plays them in order, from `index` as `PlaylistsModel.queue`.
    public func queue(_ collection: MovieCollection, at index: Int, item: UID? = nil) async -> VideoQueue? {
        guard let movies = await movies(of: collection.id),
            let queue = VideoQueue(collection: collection.id, name: collection.name, movies: movies, start: 0)
        else { return nil }
        return queue.at(VideoQueue.row(index, item: item, in: queue.items)) ?? queue
    }
}

extension VideoQueue {
    /// `index` while its row plays `item`, else `item`'s first row, else `index`.
    static func row(_ index: Int, item: UID?, in items: [Item]) -> Int {
        guard let item, !(items.indices.contains(index) && items[index].id == item) else { return index }
        return items.firstIndex { $0.id == item } ?? index
    }
}

extension HomeEntry {
    /// The playlist or collection a Continue watching or Next up title plays in, at the title's row.
    public func queue(playlists: PlaylistsModel, collections: CollectionsModel) async -> VideoQueue? {
        let item = item?.id ?? video?.id
        if let playlist, let progress = playlistProgress {
            return await playlists.queue(playlist, at: progress.index, item: item)
        }
        if let collection, let progress = collectionProgress {
            return await collections.queue(collection, at: progress.index, item: item)
        }
        return nil
    }
}

extension Catalog {
    /// The row of `rows`, a playlist's play order, that Play on entry `entryId` starts from: where Play on what
    /// the entry holds would start among its rows. A show's or season's by `resumeTarget`'s rule; a collection's
    /// movie in progress, else the one after the last watched; a channel's video in progress, else its newest;
    /// else the entry's first row. Nil when the entry has no rows.
    public func start(ofEntry entryId: UID, in rows: [PlayOrderRow]) -> Int? {
        let own = rows.indices.filter { rows[$0].entryId == entryId }
        guard let first = own.first else { return nil }
        let items = own.compactMap { item(rows[$0].itemId) ?? rows[$0].item }
        let newestFirst = own.compactMap { rows[$0].video }.sorted { ($0.publishedOn ?? "") > ($1.publishedOn ?? "") }
        let target: UID? =
            switch rows[first].kind {
            case .episode: resumeTarget(among: items)?.id
            case .movie: resumePoint(items)?.id
            case .video: (newestFirst.first { $0.positionMs > 0 } ?? newestFirst.first)?.id
            default: nil
            }
        return target.flatMap { id in own.first { rows[$0].itemId == id } } ?? first
    }
}
