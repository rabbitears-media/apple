import Foundation
import HTTPTypes
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

extension Fixtures {
    /// A server whose Health lists `features`.
    static func health(features: [String]) -> String {
        #"{"status":"ok","version":"0.64.0","setupRequired":false,"passwordReset":false,"features":["#
            + features.map { #""\#($0)""# }.joined(separator: ",") + "]}"
    }

    static let meRequesting = me.replacingOccurrences(of: #""requests":false"#, with: #""requests":true"#)

    /// A DiscoverTitle.
    static func discoverTitle(
        _ id: Int, _ kind: String = "movie", title: String? = nil, date: String? = "2024-05-01", item: UID? = nil,
        request: (id: UID, status: String)? = nil
    ) -> String {
        var fields = [#""kind":"\#(kind)""#, #""tmdbId":\#(id)"#, #""title":"\#(title ?? "Title \(id)")""#]
        if let date { fields.append(#""releaseDate":"\#(date)""#) }
        fields.append(#""posterUrl":"/api/v2/artwork/w500/p\#(id).jpg""#)
        if let item { fields.append(#""itemId":"\#(item)""#) }
        if let request {
            fields.append(#""request":{"id":"\#(request.id)","status":"\#(request.status)","mine":true}"#)
        }
        return "{" + fields.joined(separator: ",") + "}"
    }

    static func discoverRows(_ rows: [(String, [String])]) -> String {
        #"{"rows":["#
            + rows.map { #"{"id":"\#($0.0)","titles":[\#($0.1.joined(separator: ","))]}"# }.joined(separator: ",")
            + "]}"
    }

    static func discoverSearch(_ titles: [String]) -> String {
        #"{"titles":[\#(titles.joined(separator: ","))],"page":1,"pages":1}"#
    }

    /// A DiscoverDetails of a movie, with `collection` (its JSON) when it has one.
    static func discoverMovie(
        _ id: Int, collection: String? = nil, request: (id: UID, status: String)? = nil, item: UID? = nil
    ) -> String {
        let title = discoverTitle(id, "movie", item: item, request: request)
        let more = collection.map { #","collection":\#($0)"# } ?? ""
        return String(title.dropLast()) + #","runtimeMinutes":114,"genres":["Drama","Crime"],"seasons":[]\#(more)}"#
    }

    /// A collection of movies, named as `name`.
    static func collection(_ name: String, parts: [String]) -> String {
        #"{"id":9,"name":"\#(name)","parts":[\#(parts.joined(separator: ","))]}"#
    }

    static func season(_ number: Int, available: Bool = false, requested: Bool = false, name: String? = nil) -> String {
        #"{"number":\#(number),"name":"\#(name ?? "")","episodes":8,"airDate":"2023-0\#(number)-01","#
            + #""available":\#(available),"requested":\#(requested)}"#
    }

    /// A show's details, whose seasons are `seasons`.
    static func discoverShow(_ id: Int, seasons: [String], request: (id: UID, status: String)? = nil) -> String {
        let title = discoverTitle(id, "show", request: request)
        let runtime =
            #""runtimeMinutes":49,"genres":["Drama","Mystery"],"seasons":[\#(seasons.joined(separator: ","))]"#
        return String(title.dropLast()) + "," + runtime + "}"
    }

    /// A MediaRequest.
    static func mediaRequest(
        _ id: UID, _ tmdbId: Int, _ kind: String = "movie", status: String = "pending", seasons: [(Int, Bool)] = [],
        reason: String? = nil, item: UID? = nil
    ) -> String {
        let held = seasons.map { #"{"number":\#($0.0),"available":\#($0.1)}"# }.joined(separator: ",")
        let why = reason.map { #","reason":"\#($0)""# } ?? ""
        let library = item.map { #","itemId":"\#($0)""# } ?? ""
        return #"{"id":"\#(id)","kind":"\#(kind)","tmdbId":\#(tmdbId),"title":"Title \#(tmdbId)","#
            + #""releaseDate":"2024-05-01","status":"\#(status)","seasons":[\#(held)],"mine":true,"#
            + #""createdAt":"2026-01-01T00:00:00Z","modifiedAt":"2026-01-01T00:00:00Z"\#(why)\#(library)}"#
    }

    static func mediaRequests(_ requests: [String]) -> String { #"{"items":[\#(requests.joined(separator: ","))]}"# }
}

/// A signed-in app whose server lists Requests' features, for the models that read it.
@MainActor
final class RequestsApp {
    let app: SyncedApp
    var model: AppModel { app.model }
    var routes: RoutingTransport { app.routes }

    init(requesting: Bool = true, features: [String] = ["request-withdraw"]) async throws {
        let profile = requesting ? Fixtures.meRequesting : Fixtures.me
        app = try SyncedApp(signIn: #"{"token":"tok-1","me":\#(profile)}"#)
        routes.routes["GET /me"] = (.ok, profile)
        routes.routes["GET /health"] = (.ok, Fixtures.health(features: features))
        _ = try await app.synced()
    }

    func remove() { app.remove() }

    /// The paths, with their queries, of every call made with `method`.
    func calls(_ method: HTTPRequest.Method, _ path: String) -> [RoutingTransport.Sent] {
        routes.sent.filter { $0.method == method && $0.path == path }
    }
}
