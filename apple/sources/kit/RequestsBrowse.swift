import Foundation
import Observation
import RabbitEarsAPI

/// Requests' Browse: TMDB's five rows of titles, or what a typed query finds, each marked with what the library
/// and the requests say of it. Everything is read from the server as it is shown, and kept nowhere.
@MainActor
@Observable
public final class RequestsBrowseModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let titles: [RequestTitle]
    }

    /// The answer to a search: Movies, then TV.
    public struct Found: Equatable, Sendable {
        public let query: String
        public let movies: [RequestTitle]
        public let shows: [RequestTitle]

        /// "Nothing matches “q”." when it found neither.
        public var nothing: String? {
            movies.isEmpty && shows.isEmpty ? RequestsText.nothingMatches(query) : nil
        }
    }

    public enum Content: Equatable, Sendable {
        case loading
        case failed(String)
        case rows([Row])
        case found(Found)
    }

    /// The query as last searched, trimmed; empty shows the rows.
    public private(set) var query = ""
    public private(set) var rows: [Row]?
    public private(set) var found: Found?
    public private(set) var error: String?
    @ObservationIgnored private let app: AppModel
    /// Counts the searches made, so an answer that arrives after a newer search was asked for is dropped.
    @ObservationIgnored private var asked = 0

    public init(app: AppModel) { self.app = app }

    public var content: Content {
        if query.isEmpty {
            if let rows { return .rows(rows) }
        } else if let found {
            return .found(found)
        }
        return error.map(Content.failed) ?? .loading
    }

    /// Reads the rows, or the answer to the query now, and puts it in place of what shows; a failure leaves what
    /// shows where there is something, and is told where there is not.
    public func load() async {
        if query.isEmpty { await readRows() } else { await search(query) }
    }

    /// `text` after typing has paused for `pause`, which another keystroke ends by ending the task. An empty
    /// text shows the rows at once.
    public func typed(_ text: String, pause: Duration = searchDebounce) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            asked += 1
            (query, found, error) = ("", nil, nil)
            if rows == nil { await readRows() }
            return
        }
        guard text != query else { return }
        try? await Task.sleep(for: pause)
        guard !Task.isCancelled else { return }
        await search(text)
    }

    /// Searches for `text` now. What a newer search asked for is never replaced by this one's answer.
    public func search(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return await typed("") }
        asked += 1
        let ticket = asked
        if text != query { (query, error) = (text, nil) }
        let answer = await app.requestsRead(search: true) {
            try await $0.searchDiscover(query: .init(q: text)).ok.body.json
        }
        guard ticket == asked else { return }
        switch answer {
        case .success(let page):
            let titles = page.titles.map(RequestTitle.init).filter { $0.key != nil }
            found = Found(query: text, movies: titles.filter(\.movie), shows: titles.filter { !$0.movie })
            error = nil
        case .failure(.said(let said, _)):
            if found?.query != text {
                found = nil
                error = said
            }
        case .failure(.cancelled): break
        }
    }

    private func readRows() async {
        asked += 1
        let ticket = asked
        let answer = await app.requestsRead { try await $0.getDiscover().ok.body.json }
        guard ticket == asked else { return }
        switch answer {
        case .success(let all):
            rows = all.rows.compactMap { row in
                let titles = row.titles.map(RequestTitle.init).filter { $0.key != nil }
                return titles.isEmpty
                    ? nil : Row(id: row.id, label: RequestsText.rowLabels[row.id] ?? row.id, titles: titles)
            }
            error = nil
        case .failure(.said(let text, _)):
            if rows == nil { error = text }
        case .failure(.cancelled): break
        }
    }
}
