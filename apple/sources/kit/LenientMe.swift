import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI

/// Launch and sign-in need only Me's device, account, active profile and profiles. An answer whose Me the
/// generated client can't read whole reaches it with a Me rebuilt from those, each profile that does not read
/// left out, and every other field kept only while it reads: `requests` and `gravatar` otherwise false, which
/// hides Discover and the Gravatar switch, and the others absent. The failure goes to the server's Logs.
struct LenientMeMiddleware: ClientMiddleware {
    /// Where each operation's answer holds its Me.
    static let paths: [String: [String]] = [
        "getMe": [], "setup": ["me"], "signIn": ["me"], "resetPassword": ["me"], "exchangeSsoCode": ["me"],
        "acceptJoin": ["me"], "pollDeviceLink": ["signIn", "me"],
    ]

    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, body) = try await next(request, body, baseURL)
        guard let path = Self.paths[operationID], response.status.kind == .successful, let body else {
            return (response, body)
        }
        let data = try await Data(collecting: body, upTo: 1 << 24)
        return (response, HTTPBody(Self.mended(data, at: path, operationID: operationID)))
    }

    /// `data` as it came, unless its Me does not read and the minimum does: then with that Me in its place.
    static func mended(_ data: Data, at path: [String], operationID: String) -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: data),
            let me = value(in: root, at: path) as? [String: Any]
        else { return data }
        let failure: any Error
        do {
            _ = try read(me, as: Components.Schemas.Me.self)
            return data
        } catch {
            failure = error
        }
        guard let lenient = lenient(me),
            let mended = try? JSONSerialization.data(withJSONObject: put(lenient, in: root, at: path))
        else { return data }
        ErrorReporter.reportOnceOpen(
            String(describing: failure), context: operationID, detail: "Me read without what did not read")
        return mended
    }

    /// The minimum Me, with each other field of `me` that still reads; nil when the minimum does not read.
    static func lenient(_ me: [String: Any]) -> [String: Any]? {
        let minimum = ["device", "account", "activeProfileId", "profiles"]
        var kept = me.filter { minimum.contains($0.key) }
        kept["profiles"] = (me["profiles"] as? [Any])?.filter { (try? read($0, as: Account.self)) != nil }
        kept["requests"] = false
        kept["gravatar"] = false
        guard (try? read(kept, as: Components.Schemas.Me.self)) != nil else { return nil }
        for (key, value) in me where !minimum.contains(key) {
            var tried = kept
            tried[key] = value
            if (try? read(tried, as: Components.Schemas.Me.self)) != nil { kept = tried }
        }
        return kept
    }

    private static func read<T: Decodable>(_ value: Any, as type: T.Type) throws -> T {
        try DownloadStore.decoder.decode(
            type, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
    }

    private static func value(in root: Any, at path: [String]) -> Any? {
        path.reduce(root as Any?) { ($0 as? [String: Any])?[$1] }
    }

    private static func put(_ value: Any, in root: Any, at path: [String]) -> Any {
        guard let key = path.first, var object = root as? [String: Any] else { return value }
        object[key] = put(value, in: object[key] as Any, at: Array(path.dropFirst()))
        return object
    }
}
