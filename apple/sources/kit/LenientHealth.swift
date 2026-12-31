import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI

/// Health answers whether a server is this one, so one field that does not read must not say it is not. An
/// answer the generated client can't read whole reaches it as its version and every other field that still
/// reads: `status`, `setupRequired` and `passwordReset` otherwise `ok`, false and false, the optional ones
/// absent. The failure goes to the server's Logs. One whose version does not read passes unchanged and fails.
struct LenientHealthMiddleware: ClientMiddleware {
    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, body) = try await next(request, body, baseURL)
        guard operationID == "getHealth", response.status == .ok, let body else { return (response, body) }
        return (response, HTTPBody(Self.mended(try await Data(collecting: body, upTo: 1 << 20))))
    }

    /// `data` as it came, unless it does not read as Health and its version does: then with what reads.
    static func mended(_ data: Data) -> Data {
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let version = raw["version"] as? String
        else { return data }
        let failure: any Error
        do {
            _ = try read(raw)
            return data
        } catch {
            failure = error
        }
        var kept: [String: Any] = [
            "status": "ok", "version": version, "setupRequired": false, "passwordReset": false,
        ]
        for (key, value) in raw where key != "version" {
            var tried = kept
            tried[key] = value
            if (try? read(tried)) != nil { kept = tried }
        }
        guard let mended = try? JSONSerialization.data(withJSONObject: kept) else { return data }
        ErrorReporter.reportOnceOpen(
            String(describing: failure), context: "getHealth", detail: "Health read without what did not read")
        return mended
    }

    private static func read(_ value: [String: Any]) throws -> Components.Schemas.Health {
        try DownloadStore.decoder.decode(
            Components.Schemas.Health.self, from: JSONSerialization.data(withJSONObject: value))
    }
}
