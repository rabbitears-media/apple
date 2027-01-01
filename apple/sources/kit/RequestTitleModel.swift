import Foundation
import Observation
import RabbitEarsAPI

/// A title's page in Requests: what it is, its state, and Request: one button for a movie, with a checklist of
/// its collection's movies when it has one, and a checklist of the seasons not yet in the library or requested
/// for a show. Everything is read from the server as it is shown, and kept nowhere.
@MainActor
@Observable
public final class RequestTitleModel {
    public struct Season: Equatable, Sendable {
        var number: Int
        var name: String
        var episodes: Int
        var airDate: String?
        var available: Bool
        var requested: Bool
    }

    public struct Page: Equatable, Sendable {
        public var title: String
        public var overview: String?
        public var releaseDate: String?
        public var posterUrl: String?
        public var itemId: UID?
        public var hold: RequestHold?
        public var runtimeMinutes: Int?
        public var genres: [String]
        var seasons: [Season]
        public var collectionName: String?
        public var parts: [RequestTitle]
        /// Why a declined or failed request was, where the reader may see it.
        public var reason: String?
    }

    /// What leads the page's actions.
    public enum Lead: Equatable, Sendable {
        /// In the library; `open` is its page when the replica holds the title.
        case available(open: UID?)
        case status(RequestStatus)
        case request
    }

    public struct SeasonRow: Identifiable, Equatable, Sendable {
        public let id: Int
        public let title: String
        public let detail: String
        public let status: RequestStatus?
        /// The library has it, or a request holds it, or the request was declined.
        public let locked: Bool
        public let checked: Bool
    }

    public struct PartRow: Identifiable, Equatable, Sendable {
        public let id: Int64
        public let title: String
        public let year: String?
        public let thisMovie: Bool
        public let status: RequestStatus?
        public let locked: Bool
        public let checked: Bool
    }

    public let key: RequestKey
    public private(set) var page: Page?
    /// Why the page could not be read, while there is no page to show.
    public private(set) var error: String?
    /// What the last Request said of the title, and of the collection's movies.
    public private(set) var requestError: String?
    public private(set) var partsError: String?
    public private(set) var sending = false
    public private(set) var pickedSeasons: Set<Int> = []
    public private(set) var pickedParts: Set<Int64> = []
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let inLibrary: (UID) -> Bool

    /// `inLibrary` tells whether the replica holds a library item yet.
    public init(app: AppModel, key: RequestKey, inLibrary: @escaping (UID) -> Bool) {
        (self.app, self.key, self.inLibrary) = (app, key, inLibrary)
    }

    public var movie: Bool { key.kind == .movie }
    public var status: RequestStatus? { page?.hold?.status }
    /// A declined request takes no more asking.
    public var closed: Bool { status == .declined }
    public var year: String? { page?.releaseDate.map { String($0.prefix(4)) } }

    /// "1h 54m · Drama, Crime · Released Jan 3, 2024": a show says its seasons in place of its release.
    public var meta: String {
        guard let page else { return "" }
        return Format.joined([
            Format.duration(minutes: page.runtimeMinutes),
            movie ? nil : (page.seasons.isEmpty ? nil : Format.count(page.seasons.count, "season")),
            page.genres.joined(separator: ", "),
            movie ? page.releaseDate.flatMap { $0.isEmpty ? nil : "Released \(Format.airDate($0) ?? $0)" } : nil,
        ])
    }

    /// A library title first, else a request that still holds a movie (a show's seasons say the rest), else a
    /// movie's Request.
    public var lead: Lead? {
        guard let page else { return nil }
        if let itemId = page.itemId { return .available(open: inLibrary(itemId) ? itemId : nil) }
        if let status, movie ? status != .available : (closed || status == .failed) {
            return status.label == nil ? nil : .status(status)
        }
        return movie ? .request : nil
    }

    // MARK: Seasons

    private var openSeasons: [Season] { page?.seasons.filter { !$0.available && !$0.requested } ?? [] }
    public var pickedSeasonCount: Int { openSeasons.filter { pickedSeasons.contains($0.number) }.count }
    public var canSelectAllSeasons: Bool { pickedSeasonCount != openSeasons.count }
    public var canSelectNoSeasons: Bool { pickedSeasonCount > 0 }
    /// A declined request shows no Select, Request or counts.
    public var seasonsOpen: Bool { !movie && !closed }

    public var seasonRows: [SeasonRow] {
        (page?.seasons ?? []).map { season in
            let held = season.available || season.requested
            return SeasonRow(
                id: season.number, title: season.name.isEmpty ? "Season \(season.number)" : season.name,
                detail: Format.joined([
                    Format.count(season.episodes, "episode"), season.airDate.map { String($0.prefix(4)) },
                ]),
                status: season.available ? .available : season.requested ? (status ?? .pending) : nil,
                locked: held || closed, checked: held || pickedSeasons.contains(season.number))
        }
    }

    public var seasonsSummary: String {
        pickedSeasonCount > 0 ? RequestsText.selected(seasons: pickedSeasonCount) : RequestsText.nothingNew
    }

    public var canRequest: Bool { !sending && (movie || pickedSeasonCount > 0) }

    public func toggle(season number: Int) {
        guard openSeasons.contains(where: { $0.number == number }), !closed else { return }
        if pickedSeasons.contains(number) { pickedSeasons.remove(number) } else { pickedSeasons.insert(number) }
    }

    public func selectSeasons(all: Bool) {
        pickedSeasons = all ? Set(openSeasons.map(\.number)) : []
    }

    // MARK: Collection

    /// A collection movie the library has or a request holds; one whose request it left is open again.
    private static func held(_ part: RequestTitle) -> Bool {
        part.itemId != nil || (part.hold.map { $0.status != .available } ?? false)
    }

    private var openParts: [RequestTitle] { page?.parts.filter { !Self.held($0) } ?? [] }
    public var pickedPartCount: Int { openParts.filter { pickedParts.contains($0.tmdbId) }.count }
    public var canSelectAllParts: Bool { pickedPartCount != openParts.count }
    public var canSelectNoParts: Bool { pickedPartCount > 0 }
    public var canRequestParts: Bool { !sending && pickedPartCount > 0 }
    public var collectionName: String? { page?.collectionName }

    public var partRows: [PartRow] {
        (page?.parts ?? []).map { part in
            let held = Self.held(part)
            return PartRow(
                id: part.tmdbId, title: part.title, year: part.releaseDate.map { String($0.prefix(4)) },
                thisMovie: part.tmdbId == key.tmdbId,
                status: part.itemId != nil ? .available : held ? part.hold?.status : nil, locked: held,
                checked: held || pickedParts.contains(part.tmdbId))
        }
    }

    public var partsSummary: String {
        pickedPartCount > 0 ? RequestsText.selected(movies: pickedPartCount) : RequestsText.nothingSelected
    }

    public func toggle(part tmdbId: Int64) {
        guard openParts.contains(where: { $0.tmdbId == tmdbId }) else { return }
        if pickedParts.contains(tmdbId) { pickedParts.remove(tmdbId) } else { pickedParts.insert(tmdbId) }
    }

    public func selectParts(all: Bool) {
        pickedParts = all ? Set(openParts.map(\.tmdbId)) : []
    }

    // MARK: Reading

    /// Reads the page and puts it in place of what shows; a failure leaves a page already there.
    public func load() async {
        let key = key
        let answer = await app.requestsRead { client -> Page in
            let details =
                switch key.kind {
                case .movie: try await client.getDiscoverMovie(path: .init(tmdbId: key.tmdbId)).ok.body.json
                case .show: try await client.getDiscoverShow(path: .init(tmdbId: key.tmdbId)).ok.body.json
                }
            var page = Page(details)
            // The request's own page holds the reason; a reader who may not see it goes without.
            if let hold = page.hold, hold.status == .declined || hold.status == .failed {
                page.reason = try? await client.getRequest(path: .init(requestId: hold.id)).ok.body.json.reason
            }
            return page
        }
        switch answer {
        case .success(let read):
            page = read
            error = nil
        case .failure(.said(let text, _)):
            if page == nil { error = text }
        case .failure(.cancelled): break
        }
    }

    // MARK: Asking

    /// Asks for the movie, or the show's picked seasons; a second press while one is sent does nothing.
    public func request() async {
        guard !sending, page != nil else { return }
        let seasons = movie ? nil : openSeasons.map(\.number).filter(pickedSeasons.contains).sorted()
        guard movie || seasons?.isEmpty == false else { return }
        sending = true
        requestError = nil
        let answer = await create(key.kind == .movie ? .movie : .show, key.tmdbId, seasons: seasons)
        sending = false
        switch answer {
        case .success(let made):
            record(made)
            pickedSeasons = []
        case .failure(.said(let text, let status)):
            requestError = text
            if status == 409 { await load() }
        case .failure(.cancelled): break
        }
    }

    /// Asks for each picked movie of the collection in turn, each that is taken showing at once; the first
    /// refusal is said once the rest are tried.
    public func requestParts() async {
        guard !sending else { return }
        let ids = openParts.map(\.tmdbId).filter(pickedParts.contains)
        guard !ids.isEmpty else { return }
        sending = true
        partsError = nil
        var first: (text: String, status: Int?)?
        for id in ids {
            switch await create(.movie, id, seasons: nil) {
            case .success(let made): record(made)
            case .failure(.said(let text, let status)): first = first ?? (text, status)
            case .failure(.cancelled):
                sending = false
                return
            }
        }
        sending = false
        guard let first else {
            pickedParts = []
            return
        }
        partsError = first.text
        if first.status == 409 { await load() }
    }

    private func create(
        _ kind: Components.Schemas.TitleKind, _ tmdbId: Int64, seasons: [Int]?
    ) async -> Result<Components.Schemas.MediaRequest, RequestsFailure> {
        await app.requestsRead { client in
            let answer = try await client.createRequest(
                body: .json(.init(kind: kind, tmdbId: tmdbId, seasons: seasons)))
            if case .created(let created) = answer { return try created.body.json }
            return try answer.ok.body.json
        }
    }

    /// Puts a new request on the page: on the title, its seasons, and its row in the collection.
    private func record(_ made: Components.Schemas.MediaRequest) {
        guard var page else { return }
        let hold = RequestHold(made)
        if made.tmdbId == key.tmdbId {
            page.hold = hold
            for index in page.seasons.indices {
                page.seasons[index].requested = made.seasons.contains { $0.number == page.seasons[index].number }
            }
        }
        page.parts = page.parts.map { $0.tmdbId == made.tmdbId ? $0.holding(hold) : $0 }
        self.page = page
    }
}

extension RequestTitleModel.Page {
    init(_ details: Components.Schemas.DiscoverDetails) {
        let title = details.value1
        let more = details.value2
        self.init(
            title: title.title, overview: title.overview, releaseDate: title.releaseDate,
            posterUrl: title.posterUrl, itemId: title.itemId, hold: title.request.map(RequestHold.init),
            runtimeMinutes: more.runtimeMinutes, genres: more.genres,
            seasons: more.seasons.map {
                .init(
                    number: $0.number, name: $0.name, episodes: $0.episodes, airDate: $0.airDate,
                    available: $0.available, requested: $0.requested)
            },
            collectionName: more.collection?.value1.name,
            parts: more.collection?.value2.parts.map(RequestTitle.init) ?? [], reason: nil)
    }
}
