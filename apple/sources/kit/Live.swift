import Foundation
import Observation
import RabbitEarsAPI

public typealias LiveEvent = Components.Schemas.Event
public typealias PlaybackSession = Components.Schemas.PlaybackSession

/// What has changed while this device is signed in: the replica's commits,
/// counted by group, as the active profile hears them, and the server's
/// events while the app is in view or a player is open.
@MainActor
@Observable
public final class LiveFeed {
    /// Each counts the replica's commits to what it names; a view showing it loads again when its count moves.
    /// `watched` counts the active profile's alone, which a view follows by what each names (`watchChanged`).
    public private(set) var watched = 0
    public private(set) var stations = 0
    public private(set) var playlists = 0
    /// Profiles, offers or memberships of the device's household, and its adults' friends.
    public private(set) var household = 0
    /// Libraries and everything in them.
    public private(set) var library = 0
    public private(set) var favorites = 0
    /// Counts the programs started or ended since what is on was read (`wake`), which commits nothing: what shows
    /// what is on, and only that, reads it again when this moves.
    public private(set) var onAir = 0
    /// A line shown for a few seconds over whatever is up, as "Moved to Living Room".
    public private(set) var notice: String?

    @ObservationIgnored private var listeners: [UUID: AsyncStream<[LiveEvent]>.Continuation] = [:]
    @ObservationIgnored private var watchers: [UUID: AsyncStream<[Replica.Change]>.Continuation] = [:]
    /// The ids each of the latest watch changes named, by the `watched` count it raised; nil for everything.
    @ObservationIgnored private var watchLog: [(count: Int, ids: Set<UID>?)] = []
    static let watchLogLimit = 100
    /// The player whose item `echo` holds the watch changes of, while it plays here.
    @ObservationIgnored private weak var player: (any PlaysHere)?
    @ObservationIgnored private(set) var echo = PlaybackEcho()
    @ObservationIgnored private var noticeEnds: Task<Void, Never>?
    /// The one poll of the server's events, which `start` and `stop` share.
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var pollers = 0
    /// The one pending wake at a program's start or end, and when it is due.
    @ObservationIgnored private var waking: (at: Date, task: Task<Void, Never>)?

    public init() {}

    public func say(_ text: String) {
        notice = text
        noticeEnds?.cancel()
        noticeEnds = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// Takes a commit as `profile`, the active one, hears it: a watch-group
    /// row of another profile reaches nothing, nor does a change left with
    /// none, nor, for now, the echo of a report of what plays here (`PlaybackEcho`).
    func changed(_ change: Replica.Change, heardBy profile: UID?) {
        guard let change = change.heard(by: profile), echo.passes(change, at: player?.playingHere?.positionMs ?? 0)
        else { return }
        deliver(change)
    }

    /// Holds the watch changes `player`'s own reports cause while it plays here, for as long as it lives.
    public func follow(_ player: some PlaysHere) {
        let item = withObservationTracking {
            player.playingHere?.item
        } onChange: { [weak self, weak player] in
            Task { @MainActor in if let player { self?.follow(player) } }
        }
        // A player pausing or stopping leaves alone what another plays here.
        guard item != nil || player === self.player else { return }
        self.player = item == nil ? nil : player
        if let held = echo.play(item) { deliver(held) }
    }

    private func deliver(_ change: Replica.Change) {
        switch change.group {
        case .library: library += 1
        case .watched:
            watched += 1
            watchLog.append((watched, change.ids))
            if watchLog.count > Self.watchLogLimit { watchLog.removeFirst() }
        case .playlists: playlists += 1
        case .stations: stations += 1
        case .household: household += 1
        case .favorites: favorites += 1
        }
        // A batch still waiting, which a watcher on the main actor cannot take meanwhile, takes the change in.
        for watcher in watchers.values {
            if case .dropped(let waiting) = watcher.yield([change]) { watcher.yield(waiting + [change]) }
        }
    }

    /// Moves `onAir` once at the soonest start or end after `now` of what is
    /// on or next among `stations`, which what shows them calls on each read;
    /// an earlier moment replaces the wake armed. Tests pass a `sleep` that
    /// returns when they say; it throws when cancelled.
    public func wake(
        after stations: [Station], now: Date = Date(),
        sleep: @escaping @MainActor (Date) async throws -> Void = sleepUntil
    ) {
        let moments = stations.flatMap { [$0.onAir.now, $0.onAir.next].compactMap { $0 } }
            .flatMap { [$0.startsAt, $0.endsAt] }.filter { $0 > now }
        guard let next = moments.min(), waking.map({ next < $0.at }) ?? true else { return }
        waking?.task.cancel()
        let task = Task { [weak self] in
            guard (try? await sleep(next)) != nil, !Task.isCancelled, let self else { return }
            waking = nil
            aired()
        }
        waking = (next, task)
    }

    public static let sleepUntil: @MainActor (Date) async throws -> Void = { date in
        try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
    }

    func aired() { onAir += 1 }

    /// Whether a watch change heard after `watched` was `count` may name one
    /// of `ids`, an item, playlist or collection; true for one of everything
    /// and when those changes are no longer kept.
    public func watchChanged(_ ids: Set<UID>, since count: Int) -> Bool {
        guard count < watched, !ids.isEmpty else { return false }
        guard let oldest = watchLog.first?.count, oldest <= count + 1 else { return true }
        return watchLog.contains { $0.count > count && ($0.ids.map { !$0.isDisjoint(with: ids) } ?? true) }
    }

    /// Every change the replica commits from now on, as the active profile
    /// hears it, in order; those heard while a watcher handles a batch come
    /// to it as the next one, so it handles a burst once.
    public func changes() -> AsyncStream<[Replica.Change]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: [Replica.Change].self, bufferingPolicy: .bufferingNewest(1))
        watchers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.watchers[id] = nil } }
        return stream
    }

    /// Every batch of player events from now on.
    public func events() -> AsyncStream<[LiveEvent]> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: [LiveEvent].self)
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners[id] = nil } }
        return stream
    }

    func tell(_ batch: [LiveEvent]) {
        for listener in listeners.values { listener.yield(batch) }
    }

    /// Polls the server's events for the first caller; `stop` ends the poll with the last.
    func start(_ client: Client) {
        pollers += 1
        guard polling == nil else { return }
        polling = Task {
            await follow(client)
            // Refused or unsupported: the next caller tries again.
            if !Task.isCancelled { polling = nil }
        }
    }

    func stop() {
        pollers -= 1
        guard pollers == 0 else { return }
        polling?.cancel()
        polling = nil
    }

    /// Follows the server's events until cancelled; the catalog follows the
    /// replica instead. A resync is told as an empty batch, since what it
    /// missed is unknown. A failed poll, any refusal among them, is tried
    /// again after a growing wait; a 401 or a locked device is not asked
    /// again. True says the server no longer knows this device.
    @discardableResult
    public func follow(
        _ client: Client, sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) async -> Bool {
        var cursor: String?
        var backoff = Backoff()
        while !Task.isCancelled {
            do {
                let page = try await client.listEvents(query: .init(after: cursor)).ok.body.json
                if !page.events.isEmpty || page.resync { tell(page.events) }
                cursor = page.cursor
                backoff.succeeded()
            } catch {
                if Task.isCancelled { return false }
                if let api = APIError.from(error), api.status == 401 || api.code == .deviceLocked {
                    return api.code == .unauthorized
                }
                await sleep(backoff.failed())
            }
        }
        return false
    }
}

extension AppModel {
    /// Keeps the replica in step with the server while this device is in
    /// view, and the catalog with the replica. Every view following shares
    /// the session's one sync loop, which ends with the last of them.
    public func followLive(_ catalog: CatalogModel?, inView: Bool) async {
        guard inView, let sync else { return }
        // Back in view, a server reached locally for now may answer at its public address again.
        if let route = endpoint?.route { Task { await route.recheckPublic() } }
        let changes = live.changes()
        sync.follow()
        defer { sync.unfollow() }
        // The first snapshot may have landed between the catalog's first read and listening.
        if catalog?.loaded == false { await catalog?.load() }
        await loadFavorites()
        for await batch in changes {
            await catalog?.heard(batch)
            // A profile changed, as its Hide setting or its name.
            if batch.contains(where: { $0.group == .household }) { await reload() }
            // A ceiling or an allow list decides which stars the profile may open, which the catalog reads too.
            if batch.contains(where: { $0.group == .favorites || CatalogModel.reads($0) }) { await loadFavorites() }
        }
    }
}
