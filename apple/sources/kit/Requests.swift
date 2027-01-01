import Foundation
import RabbitEarsAPI

public typealias RequestStatus = Components.Schemas.MediaRequestStatus

/// What Requests says, word for word as the web client does.
public enum RequestsText {
    public static let title = "Requests"
    public static let browse = "Browse"
    public static let mine = "My requests"
    public static let searchLabel = "Search Requests"
    public static let searchPrompt = "Search movies and TV to request"
    public static let searchUnavailable = "Search is unavailable right now. Try again in a moment."
    public static let alreadyAvailable = "This title is already in the library."
    public static let declined = "This title’s request was declined."
    public static let none = "You have not requested anything yet."
    public static let off = "Requests are turned off."
    public static let loading = "Loading"
    public static let movies = "Movies"
    public static let tv = "TV"
    public static let request = "Request"
    public static let withdraw = "Withdraw"
    public static let reason = "Reason"
    public static let available = "Available"
    public static let seasons = "Seasons"
    public static let select = "Select"
    public static let all = "All"
    public static let noneSelected = "None"
    public static let thisMovie = "This movie"
    public static let nothingSelected = "Nothing selected"
    public static let nothingNew = "Nothing new to request"

    /// The browse rows' labels by the server's row id; a row this build does not know is labeled by its id.
    static let rowLabels = [
        "trending": "Trending", "popular_movies": "Popular movies", "popular_shows": "Popular shows",
        "upcoming_movies": "Upcoming movies", "upcoming_shows": "Upcoming shows",
    ]

    public static func nothingMatches(_ query: String) -> String { "Nothing matches “\(query)”." }
    public static func selected(movies count: Int) -> String { "\(Format.count(count, "movie")) selected" }
    public static func selected(seasons count: Int) -> String { "\(Format.count(count, "season")) selected" }
    public static func seasonsAvailable(_ have: Int, of total: Int) -> String {
        "\(have) of \(Format.count(total, "season")) available"
    }
}

extension RequestStatus {
    /// What a status is called; nil for one this build does not know, which shows no tag.
    public var label: String? {
        switch self {
        case .pending: "Requested"
        case .approved: "Approved"
        case .processing: "Processing"
        case .failed: "Failed"
        case .declined: "Declined"
        case .available: "Available"
        case .unknown: nil
        }
    }

    /// 0xRRGGBB, the same as the web client's status colors.
    public var rgb: UInt32 {
        switch self {
        case .pending: 0xF2B33D
        case .approved: 0xF2F2F7
        case .processing: 0x64A8FF
        case .failed: 0xFF6B6B
        case .declined, .unknown: 0x98989D
        case .available: 0x5BD47A
        }
    }
}

/// A title of TMDB's, as Requests names one.
public struct RequestKey: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case movie, show }
    public let kind: Kind
    public let tmdbId: Int64

    public init(_ kind: Kind, _ tmdbId: Int64) { (self.kind, self.tmdbId) = (kind, tmdbId) }

    init?(_ kind: Components.Schemas.TitleKind, _ tmdbId: Int64) {
        switch kind {
        case .movie: self.init(Kind.movie, tmdbId)
        case .show: self.init(Kind.show, tmdbId)
        case .unknown: return nil
        }
    }
}

extension RequestKey {
    /// What colors its placeholder: an id whose last byte the TMDB id decides, as a card of the title has.
    public var tint: UID { RequestTitle.tint(tmdbId) }
    public var placeholder: PlaceholderKind { kind == .movie ? .movie : .show }
}

/// Where a title opens: the library's own page, else its page in Requests.
public enum RequestTarget: Hashable, Sendable {
    case library(UID)
    case page(RequestKey)
}

/// The request for a title as far as the caller may read it.
public struct RequestHold: Hashable, Sendable {
    public let id: UID
    public let status: RequestStatus
    public let mine: Bool

    init(_ request: Components.Schemas.DiscoverTitleRequest) {
        (id, status, mine) = (request.id, request.status, request.mine)
    }
    init(_ request: Components.Schemas.MediaRequest) { (id, status, mine) = (request.id, request.status, true) }
}

/// A title of TMDB's as a row, card or checklist entry shows it, marked with what the library and the requests
/// say of it.
public struct RequestTitle: Identifiable, Hashable, Sendable {
    public let key: RequestKey?
    public let tmdbId: Int64
    public let movie: Bool
    public let title: String
    public let releaseDate: String?
    public let posterUrl: String?
    public let itemId: UID?
    public let hold: RequestHold?

    init(_ title: Components.Schemas.DiscoverTitle) {
        key = RequestKey(title.kind, title.tmdbId)
        (tmdbId, movie, self.title) = (title.tmdbId, title.kind == .movie, title.title)
        (releaseDate, posterUrl, itemId) = (title.releaseDate, title.posterUrl, title.itemId)
        hold = title.request.map(RequestHold.init)
    }

    /// The same title, held by `hold`.
    func holding(_ hold: RequestHold) -> RequestTitle {
        RequestTitle(
            key: key, tmdbId: tmdbId, movie: movie, title: title, releaseDate: releaseDate, posterUrl: posterUrl,
            itemId: itemId, hold: hold)
    }

    init(
        key: RequestKey?, tmdbId: Int64, movie: Bool, title: String, releaseDate: String?, posterUrl: String?,
        itemId: UID?, hold: RequestHold?
    ) {
        (self.key, self.tmdbId, self.movie, self.title) = (key, tmdbId, movie, title)
        (self.releaseDate, self.posterUrl, self.itemId, self.hold) = (releaseDate, posterUrl, itemId, hold)
    }

    public var id: String { "\(movie ? "movie" : "show")-\(tmdbId)" }

    /// What a page shows of its state: in the library, else its request's status.
    public var state: RequestStatus? { itemId != nil ? .available : hold?.status }

    /// "Movie · 2024".
    public var caption: String { RequestTitle.caption(movie: movie, releaseDate: releaseDate) }

    /// "Title, Movie, 2024, Requested".
    public var spoken: String {
        [title, movie ? "Movie" : "TV", releaseDate.map { String($0.prefix(4)) }, state?.label]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The page it opens: the library's when it has the title and the replica holds it, else its own. A title
    /// the replica lacks yet opens in Requests, which says Available.
    public func target(inLibrary: (UID) -> Bool) -> RequestTarget? {
        if let itemId, inLibrary(itemId) { return .library(itemId) }
        return key.map(RequestTarget.page)
    }

    /// What colors its placeholder: an id whose last byte the TMDB id decides.
    public var tint: UID { RequestTitle.tint(tmdbId) }
    public var placeholder: PlaceholderKind { movie ? .movie : .show }

    static func caption(movie: Bool, releaseDate: String?) -> String {
        Format.joined([movie ? "Movie" : "TV", releaseDate.map { String($0.prefix(4)) }])
    }

    static func tint(_ tmdbId: Int64) -> UID {
        var bytes = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)).uuid
        bytes.15 = UInt8(truncatingIfNeeded: tmdbId)
        return UID(uuid: UUID(uuid: bytes))
    }
}

/// What a failed Requests call says. A `requests_off` answer reads Me again, so the screens go with the setting.
extension AppModel {
    func requestsFailure(_ error: any Error, search: Bool = false) async -> String {
        switch APIError.from(error)?.code {
        case .available: return RequestsText.alreadyAvailable
        case .requestDeclined: return RequestsText.declined
        case .upstreamUnavailable where search: return RequestsText.searchUnavailable
        case .requestsOff:
            await reload()
            return RequestsText.off
        default: return AppError.text(error)
        }
    }
}

extension AppModel {
    /// Whether Requests is offered: the profile may ask, as Me says, and the server takes withdrawing.
    public var requestsOffered: Bool {
        me?.requests == true && endpoint?.features.has(.requestWithdraw) == true
    }

    /// Reads what a Requests screen shows again, with no sign of it, on each request event the server sends
    /// while it is shown.
    public func followRequests(reread: @escaping @MainActor () async -> Void) async {
        guard let client else { return }
        let kinds: [EventKind] = [.request]
        let events = live.events()
        live.start(client, kinds: kinds)
        defer { live.stop(kinds: kinds) }
        for await batch in events where batch.isEmpty || batch.contains(where: { $0.kind == .request }) {
            await reread()
        }
    }

    /// Reads Me again on each household event while the app is in view: the server's requests setting, and Me's
    /// `requests` with it, changes only by this event, which no replica change carries.
    public func followHousehold(inView: Bool) async {
        guard inView, let client else { return }
        let kinds: [EventKind] = [.household]
        let events = live.events()
        live.start(client, kinds: kinds)
        defer { live.stop(kinds: kinds) }
        for await batch in events where batch.isEmpty || batch.contains(where: { $0.kind == .household }) {
            await reload()
        }
    }
}

extension AppModel {
    /// The answer of `call`, else what its failure says.
    func requestsRead<T>(search: Bool = false, _ call: (Client) async throws -> T) async -> Result<T, RequestsFailure> {
        do {
            return .success(try await call(try signedInClient()))
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            if (error as? URLError)?.code == .cancelled { return .failure(.cancelled) }
            return .failure(.said(await requestsFailure(error, search: search), status: APIError.from(error)?.status))
        }
    }
}

enum RequestsFailure: Error, Equatable {
    /// The call was put aside for another; it says nothing.
    case cancelled
    case said(String, status: Int?)

    var text: String? {
        if case .said(let text, _) = self { text } else { nil }
    }
}
