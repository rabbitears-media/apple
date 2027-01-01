import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization

/// An endpoint, parameter or behavior a server has from a release after `ActionQueue.replayVersion`, which
/// its Health lists by `name` once it has it. A feature that depends on one turns on only where it is listed;
/// elsewhere it is hidden or degraded, never an error.
public struct ServerFeature: Hashable, Sendable {
    public let name: String
    /// The server release that introduced it.
    public let since: String

    /// `DELETE /requests/{requestId}?withdraw=true`, which Requests' Withdraw sends.
    public static let requestWithdraw = ServerFeature(name: "request-withdraw", since: "0.64.0")

    /// Every feature this build asks a server about.
    static let known: [ServerFeature] = [requestWithdraw]
}

/// The feature names the server's Health last listed: none until it answers, and none when it lists none.
/// Every copy of an endpoint shares it.
public final class ServerFeatures: Sendable {
    private let listed = Mutex<Set<String>>([])

    public func has(_ feature: ServerFeature) -> Bool { listed.withLock { $0.contains(feature.name) } }

    fileprivate func learn(_ names: [String]) { listed.withLock { $0 = Set(names) } }
}

/// Reads `features` off each Health answer on its way to the generated client, whose Health may predate it.
struct FeaturesMiddleware: ClientMiddleware {
    let features: ServerFeatures

    private struct Listed: Decodable {
        let features: [String]?
    }

    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, body) = try await next(request, body, baseURL)
        guard operationID == "getHealth", response.status == .ok, let body else { return (response, body) }
        let data = try await Data(collecting: body, upTo: 1 << 20)
        if let listed = try? JSONDecoder().decode(Listed.self, from: data) { features.learn(listed.features ?? []) }
        return (response, HTTPBody(data))
    }
}
