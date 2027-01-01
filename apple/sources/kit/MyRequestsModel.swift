import Foundation
import Observation
import RabbitEarsAPI

/// Requests' My requests: the active profile's own requests, newest first, each with Withdraw. Everything is
/// read from the server as it is shown, and kept nowhere.
@MainActor
@Observable
public final class MyRequestsModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: UID
        public let title: RequestTitle
        public let status: RequestStatus
        /// "1 of 3 seasons available", for a show that asked for seasons.
        public let seasons: String?
        public let reason: String?

        init(_ request: Components.Schemas.MediaRequest) {
            id = request.id
            title = RequestTitle(
                kind: request.kind, tmdbId: request.tmdbId, title: request.title, releaseDate: request.releaseDate,
                posterUrl: request.posterUrl, itemId: request.itemId, hold: RequestHold(request))
            status = request.status
            seasons =
                request.seasons.isEmpty
                ? nil
                : RequestsText.seasonsAvailable(request.seasons.filter(\.available).count, of: request.seasons.count)
            reason = request.reason
        }

        /// A request the library now has opens the library's page; any other opens the title's in Requests.
        public func target(inLibrary: (UID) -> Bool) -> RequestTarget? {
            status == .available ? title.target(inLibrary: inLibrary) : title.key.map(RequestTarget.page)
        }
    }

    /// Nil until the first read.
    public private(set) var rows: [Row]?
    /// Why the list could not be read while there is none to show, or what the last Withdraw said.
    public private(set) var error: String?
    /// The requests a Withdraw is sending, so one pressed twice is sent once.
    public private(set) var withdrawing: Set<UID> = []
    @ObservationIgnored private let app: AppModel

    public init(app: AppModel) { self.app = app }

    /// Reads the list and puts it in place of what shows; a failure leaves a list already there.
    public func load() async {
        switch await app.requestsRead({ try await $0.listRequests(query: .init(mine: true)).ok.body.json }) {
        case .success(let list):
            rows = list.items.map(Row.init)
            error = nil
        case .failure(.said(let text, _)):
            if rows == nil { error = text }
        case .failure(.cancelled): break
        }
    }

    /// Takes back the profile's own ask, and drops the row once the server has. A refusal is said, and the list
    /// read again.
    public func withdraw(_ row: Row) async {
        guard withdrawing.insert(row.id).inserted else { return }
        defer { withdrawing.remove(row.id) }
        error = nil
        let answer = await app.requestsRead {
            _ = try await $0.deleteRequest(path: .init(requestId: row.id), query: .init(withdraw: true)).noContent
        }
        switch answer {
        case .success: rows = rows?.filter { $0.id != row.id }
        case .failure(.said(let text, _)):
            await load()
            error = text
        case .failure(.cancelled): break
        }
    }
}

extension RequestTitle {
    init(
        kind: Components.Schemas.TitleKind, tmdbId: Int64, title: String, releaseDate: String?, posterUrl: String?,
        itemId: UID?, hold: RequestHold?
    ) {
        self.init(
            key: RequestKey(kind, tmdbId), tmdbId: tmdbId, movie: kind == .movie, title: title,
            releaseDate: releaseDate, posterUrl: posterUrl, itemId: itemId, hold: hold)
    }
}
