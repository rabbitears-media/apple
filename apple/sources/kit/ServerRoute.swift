import Foundation
import HTTPTypes
import OpenAPIRuntime
import RabbitEarsAPI
import Synchronization

/// What this device keeps of the server it signs in at, from a Me that
/// carries `serverKey`: its id, the pin of its TLS key, and `address`, a
/// hint: the address signed in at, or where the server was last found on
/// its own network.
public struct ServerPin: Codable, Equatable, Sendable {
    public var serverId: UID
    public var spkiSha256: String
    public var address: URL

    public init(serverId: UID, spkiSha256: String, address: URL) {
        (self.serverId, self.spkiSha256, self.address) = (serverId, spkiSha256, address)
    }
}

/// What reaches past HTTP: a TLS handshake that reports the key presented,
/// and Bonjour. Tests pass their own.
public struct LocalNetwork: Sendable {
    /// The pin of the key a TLS handshake with the host and port presents,
    /// whatever it is; throws when no handshake completes.
    public var presentedKey: @Sendable (_ host: String, _ port: Int) async throws -> String
    /// The servers found on the local network, as they are found; it ends when the search gives up.
    public var browse: @Sendable () async -> AsyncStream<FoundServer>

    public init(
        presentedKey: @escaping @Sendable (String, Int) async throws -> String,
        browse: @escaping @Sendable () async -> AsyncStream<FoundServer>
    ) {
        self.presentedKey = presentedKey
        self.browse = browse
    }

    public static let system = LocalNetwork(
        presentedKey: { try await TLSProbe.presentedKey(host: $0, port: $1) },
        browse: { await BonjourBrowser.candidates(for: .seconds(5)) })

    /// Beside a test's transport: no handshake completes and nothing is found.
    static let none = LocalNetwork(
        presentedKey: { _, _ in throw URLError(.secureConnectionFailed) }, browse: { AsyncStream { $0.finish() } })
}

/// Where a server is reached now, beneath the address a session was signed
/// in at, which stays its identity. With a pin, an address on the server's
/// own network is reached over TLS at its host and port with the pin
/// checked, and its media over plain http there; a public https address is
/// reached as it is. Every copy of a `ServerEndpoint` shares one.
public final class ServerRoute: Sendable {
    public enum Change: Equatable, Sendable {
        /// A server only its own network reaches answered at a new address, which replaces the hint.
        case moved(URL)
        /// A server signed in to at its public address is reached on its own network for now.
        case local(URL)
        /// The public address answers again.
        case returned
    }

    /// After a rediscovery finds nothing, triggers within this time only fail, as offline answers do.
    static let rest = Duration.seconds(DownloadStore.offlineGrace)
    /// How long a found address has to answer Health.
    static let patience = Duration.seconds(5)

    private struct State {
        var serverId: UID?
        var pin: String?
        /// Replaces the address signed in at.
        var hint: URL?
        /// The local address a public server was found at.
        var local: URL?
        var network = LocalNetwork.system
        var transport: (any ClientTransport)?
        var changed: (@Sendable (Change) -> Void)?
        var rediscovering: Task<URL?, Never>?
        var failedAt: ContinuousClock.Instant?
        var rechecking = false
        /// Set once a session gives the route what it rediscovers with; sign-in and address checks never are.
        var prepared = false
        /// By base: whether its Health last answered the server's id, and when.
        var verdicts: [URL: (proved: Bool, at: ContinuousClock.Instant)] = [:]
        var proving: [URL: Task<Bool, Never>] = [:]
    }

    /// The address signed in at.
    let address: URL
    let trust: ServerTrust
    private let state = Mutex(State())

    init(address: URL, trust: ServerTrust = .shared) {
        self.address = address
        self.trust = trust
    }

    public var serverId: UID? { state.withLock { $0.serverId } }
    public var pin: String? { state.withLock { $0.pin } }

    /// Whether the address now used is on the server's own network, reached with the pin over TLS.
    public var pinned: Bool { state.withLock { Self.pinned($0, address) } }

    /// The base every call carrying the token goes to.
    public var apiBase: URL { state.withLock { Self.apiBase($0, address) } }

    /// The base media streams, which carry no token, go to: plain http at a local address.
    public var mediaBase: URL { state.withLock { Self.current($0, address) } }

    /// Takes the server's key, and the hint kept for it.
    func adopt(pin: String, serverId: UID?, hint: URL? = nil) {
        let base = state.withLock {
            $0.pin = pin
            $0.serverId = serverId ?? $0.serverId
            if let hint, hint != address { $0.hint = hint }
            return Self.pinned($0, address) ? Self.apiBase($0, address) : nil
        }
        if let base { trust.pin(pin, at: base) }
    }

    func learn(serverId: UID?) { state.withLock { $0.serverId = $0.serverId ?? serverId } }

    /// What rediscovery uses, and what hears of each change it makes.
    func use(
        network: LocalNetwork, transport: (any ClientTransport)?, changed: (@Sendable (Change) -> Void)?
    ) {
        state.withLock {
            $0.network = network
            $0.transport = transport
            $0.changed = changed
            $0.prepared = true
        }
    }

    /// Whether `base` is this server: its Health answers the server's id.
    /// A verdict stands for `rest`, and a check under way is joined. Nil,
    /// unasked, before a session knows the server's id and key.
    func proves(at base: URL) async -> Bool? {
        enum Next {
            case known(Bool?)
            case ask(Task<Bool, Never>)
        }
        let next: Next = state.withLock { state in
            guard state.prepared, let id = state.serverId, state.pin != nil else { return .known(nil) }
            if let verdict = state.verdicts[base], ContinuousClock.now - verdict.at < Self.rest {
                return .known(verdict.proved)
            }
            if let running = state.proving[base] { return .ask(running) }
            let transport = state.transport
            let check = Task { await Self.answers(id, at: base, transport: transport) }
            state.proving[base] = check
            return .ask(check)
        }
        switch next {
        case .known(let proved): return proved
        case .ask(let check):
            let proved = await check.value
            state.withLock { state in
                guard state.proving[base] == check else { return }
                state.proving[base] = nil
                state.verdicts[base] = (proved, .now)
            }
            return proved
        }
    }

    /// Whether Health at `base`, asked with no token past every middleware, answers `id`.
    private static func answers(_ id: UID, at base: URL, transport: (any ClientTransport)?) async -> Bool {
        let client = Client.connect(to: base, token: nil, transport: transport)
        let health = try? await within(patience) { try await client.getHealth().ok.body.json }
        return health?.serverId == id
    }

    /// Looks for the server by its id on the local network, and moves to
    /// the first address that proves it. Joins a search under way; after
    /// one that found nothing, none starts for `rest`. True once found.
    func rediscover() async -> Bool {
        let attempt: Task<URL?, Never>? = state.withLock { state in
            if let running = state.rediscovering { return running }
            guard let id = state.serverId, let pin = state.pin else { return nil }
            if let failed = state.failedAt, ContinuousClock.now - failed < Self.rest { return nil }
            let (network, transport, trust) = (state.network, state.transport, trust)
            let search = Task { await Self.find(id, pin: pin, network: network, transport: transport, trust: trust) }
            state.rediscovering = search
            return search
        }
        guard let attempt else { return false }
        let found = await attempt.value
        let (change, changed): (Change?, (@Sendable (Change) -> Void)?) = state.withLock { state in
            // Another caller waiting on the same search applied it.
            guard state.rediscovering == attempt else { return (nil, nil) }
            state.rediscovering = nil
            guard let found else {
                state.failedAt = .now
                return (nil, nil)
            }
            state.failedAt = nil
            if (state.hint ?? address).scheme == "https" {
                state.local = found
                return (.local(found), state.changed)
            }
            state.hint = found
            return (.moved(found), state.changed)
        }
        if let change { changed?(change) }
        return found != nil
    }

    /// The first server found whose Bonjour id, when it gives one, is
    /// `id`, and whose Health answers `id` over TLS with the pin checked.
    private static func find(
        _ id: UID, pin: String, network: LocalNetwork, transport: (any ClientTransport)?, trust: ServerTrust
    ) async -> URL? {
        for await candidate in await network.browse() {
            if let advertised = candidate.id, advertised != id { continue }
            let plain = candidate.endpoint.baseURL
            let secure = https(plain)
            trust.pin(pin, at: secure)
            if await answers(id, at: secure, transport: transport) { return plain }
        }
        return nil
    }

    /// While a server signed in to at its public address is reached
    /// locally: asks the public address for Health, and goes back to it
    /// when it answers with the server's id.
    func recheckPublic() async {
        let asking: (UID, (any ClientTransport)?)? = state.withLock { state in
            guard state.local != nil, !state.rechecking, let id = state.serverId else { return nil }
            state.rechecking = true
            return (id, state.transport)
        }
        guard let (id, transport) = asking else { return }
        let target = state.withLock { $0.hint ?? address }
        let proved = await Self.answers(id, at: target, transport: transport)
        let changed: (@Sendable (Change) -> Void)?? = state.withLock { state in
            state.rechecking = false
            state.verdicts[target] = (proved, .now)
            guard proved, state.local != nil else { return nil }
            state.local = nil
            return .some(state.changed)
        }
        if let changed { changed?(.returned) }
    }

    private static func current(_ state: State, _ address: URL) -> URL { state.local ?? state.hint ?? address }

    private static func pinned(_ state: State, _ address: URL) -> Bool {
        state.pin != nil && current(state, address).scheme == "http"
    }

    private static func apiBase(_ state: State, _ address: URL) -> URL {
        pinned(state, address) ? https(current(state, address)) : current(state, address)
    }

    /// The same host and port over TLS.
    static func https(_ url: URL) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.port = url.port ?? ServerEndpoint.defaultPort
        parts?.scheme = "https"
        return parts?.url ?? url
    }

    /// `work`, or `URLError.timedOut` once `limit` passes.
    static func within<T: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw URLError(.timedOut)
            }
            return try await group.next()!
        }
    }
}

/// Sends each call to the route's base, beneath the offline layer, and
/// decides whether what came back is the server's: an answer the caller
/// can use is; anything else, short of the caller giving up, is only once
/// Health at that base answers the server's id. One that is not means the
/// server is lost there: a rediscovery that finds it sends the call again
/// at its address, and one that finds nothing fails the call as the
/// server not answering. A POST that timed out or lost its connection is
/// sent again only to a server that moved. `reached` runs for each answer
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
            failure = URLError(.cannotConnectToHost)
        } catch {
            if let standing = await standing(error, at: base, refusedBefore: refused) { throw standing }
            failure = error
        }
        guard await route.rediscover() else {
            // Not the server's answer: it reads as no answer, as offline does.
            let unanswered: any Error = APIError.from(failure) == nil ? failure : URLError(.cannotConnectToHost)
            throw Self.untrusted(at: base, refusedBefore: refused, route) ?? unanswered
        }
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
        guard await route.proves(at: base) != false else { return false }
        await reached?()
        return true
    }

    /// The error a call fails with when it stands; nil when it is not the
    /// server's, which is lost at `base`. `reached` runs for a server's error answer.
    private func standing(_ error: any Error, at base: URL, refusedBefore: Int) async -> (any Error)? {
        if Self.cancelled(error) { return error }
        let proved = await route.proves(at: base)
        if proved == true, APIError.from(error) != nil { await reached?() }
        guard proved != false else { return nil }
        return Self.untrusted(at: base, refusedBefore: refusedBefore, route) ?? error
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
