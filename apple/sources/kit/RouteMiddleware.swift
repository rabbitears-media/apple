import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI

/// Sends each call to the route's base, beneath the offline layer, and
/// decides whether what came back is the server's: an answer the caller
/// can use is; anything else, short of the caller giving up, is only once
/// Health at that base answers the server's id. One that is not means the
/// server is lost there: a rediscovery that finds it sends the call again
/// at its address, and one that finds nothing fails the call as the
/// server not answering. A POST that something other than the server
/// answered is never sent again, and one that timed out or lost its
/// connection only to a server that moved. `reached` runs for each answer
/// that is the server's.
struct RouteMiddleware: ClientMiddleware {
    let route: ServerRoute
    var reached: (@Sendable () async -> Void)?

    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        // A body read once can't be sent a second time.
        var body = body
        if let once = body, once.iterationBehavior == .single {
            body = HTTPBody(try await Data(collecting: once, upTo: .max))
        }
        let base = route.apiBase
        let refused = route.trust.refusals(at: base)
        let failure: any Error
        do {
            let answer = try await next(request, body, Self.rebase(baseURL, onto: base))
            if await stands(answer.0, to: request, at: base) { return answer }
            failure = Unproven()
        } catch {
            if let standing = await standing(error, at: base, refusedBefore: refused) { throw standing }
            failure = error
        }
        guard await route.rediscover() else {
            // Not the server's answer: it reads as no answer, as offline does.
            throw Self.untrusted(at: base, refusedBefore: refused, route) ?? Self.unanswered(failure)
        }
        // Whatever answered may have passed the call on to the server, which then has it.
        if request.method == .post, Self.answered(failure) { throw Self.unanswered(failure) }
        // Found where it was, the server may have the first one still in hand.
        if request.method == .post, route.apiBase == base, Self.mayHaveArrived(failure) { throw failure }
        do {
            let answer = try await next(request, body, Self.rebase(baseURL, onto: route.apiBase))
            await reached?()
            return answer
        } catch {
            if APIError.from(error) != nil { await reached?() }
            throw error
        }
    }

    /// Whether an answer is the server's: one the caller can use, or one
    /// from an address Health proves. `reached` runs for each that is.
    private func stands(_ response: HTTPResponse, to request: HTTPRequest, at base: URL) async -> Bool {
        if Self.usable(response, to: request) {
            await reached?()
            return true
        }
        if Self.cancelled(nil) { return true }
        // Before the server's id and key are known, every answer stands as it came.
        guard await route.proves(at: base, answered: true) != false else { return false }
        await reached?()
        return true
    }

    /// The error a call fails with when it stands; nil when it is not the
    /// server's, which is lost at `base`. `reached` runs for a server's error answer.
    private func standing(_ error: any Error, at base: URL, refusedBefore: Int) async -> (any Error)? {
        if Self.cancelled(error) { return error }
        let proved = await route.proves(at: base, answered: APIError.from(error) != nil)
        if proved == true, APIError.from(error) != nil { await reached?() }
        guard proved != false else { return nil }
        return Self.untrusted(at: base, refusedBefore: refusedBefore, route) ?? error
    }

    /// An answer that was not the server's, which a caller sees as none.
    private struct Unproven: Error {}

    private static func answered(_ failure: any Error) -> Bool {
        failure is Unproven || APIError.from(failure) != nil
    }

    private static func unanswered(_ failure: any Error) -> any Error {
        answered(failure) ? URLError(.cannotConnectToHost) : failure
    }

    /// A refused key cancels the handshake, which would read as the caller giving up.
    private static func untrusted(at base: URL, refusedBefore: Int, _ route: ServerRoute) -> URLError? {
        route.trust.refusals(at: base) > refusedBefore ? URLError(.serverCertificateUntrusted) : nil
    }

    /// The caller gave up. A refused pin surfaces as `URLError.cancelled`, which is not this.
    private static func cancelled(_ error: (any Error)?) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? ClientError)?.underlyingError is CancellationError
    }

    /// A 2xx whose Content-Type, when it names one, is one the request's
    /// Accept, when it has one, takes; a proxy's or captive portal's page is not.
    static func usable(_ response: HTTPResponse, to request: HTTPRequest) -> Bool {
        guard response.status.kind == .successful else { return false }
        guard let type = response.headerFields[.contentType].map({ mediaType($0) }),
            let accept = request.headerFields[.accept]
        else { return true }
        return accept.split(separator: ",").map { mediaType($0) }.contains { range in
            range == "*/*" || range == type || (range.hasSuffix("/*") && type.hasPrefix(range.dropLast()))
        }
    }

    /// The type/subtype of a media type or range, without its parameters.
    private static func mediaType(_ value: some StringProtocol) -> String {
        (value.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    private static func mayHaveArrived(_ error: any Error) -> Bool {
        let code = ((error as? ClientError)?.underlyingError as? URLError ?? error as? URLError)?.code
        return code == .timedOut || code == .networkConnectionLost
    }

    /// `url` with the scheme, host and port of `base`.
    static func rebase(_ url: URL, onto base: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = base.scheme
        parts.host = base.host(percentEncoded: false)
        parts.port = base.port
        return parts.url ?? url
    }
}
