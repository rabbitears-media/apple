import Foundation
import GRDB
import Observation
import RabbitEarsAPI
import SwiftUI

public typealias Home = Components.Schemas.Home
public typealias HomeRow = Components.Schemas.HomeRow
public typealias HomeRowKind = Components.Schemas.HomeRowKind
public typealias HomeEntry = Components.Schemas.HomeEntry
public typealias HomeRowSetting = Components.Schemas.HomeRowSetting

extension HomeRowSetting {
    /// Each of `profiles`' Home rows after Continue watching, in order: each kind the profile placed, by its
    /// place, then each it placed none of, shown, in Home's own order. A profile the replica lacks has none.
    static func read(_ db: Database, profiles: [UID]) throws -> [UID: [HomeRowSetting]] {
        let ids = ReplicaRows.json(profiles)
        let known = try UID.fetchAll(
            db, sql: "SELECT id FROM account WHERE id IN (SELECT unhex(value, '-') FROM json_each(?))",
            arguments: [ids])
        var placed: [UID: [String: (position: Int, enabled: Bool)]] = [:]
        for row in try Row.fetchAll(
            db,
            sql: """
                SELECT account_id, kind, position, enabled FROM home_row
                WHERE account_id IN (SELECT unhex(value, '-') FROM json_each(?))
                """, arguments: [ids])
        {
            placed[row["account_id"], default: [:]][row["kind"]] = (row["position"], row["enabled"])
        }
        let kinds = KindPayload.allCases.map(\.rawValue)
        return Dictionary(
            known.map { id in
                let rows = kinds.enumerated().map { rank, kind in
                    let place = placed[id]?[kind]
                    return (kind: kind, position: place?.position ?? 100 + rank, enabled: place?.enabled ?? true)
                }
                .sorted { ($0.position, $0.kind) < ($1.position, $1.kind) }
                return (id, rows.map { HomeRowSetting(kind: .init(serverValue: $0.kind), enabled: $0.enabled) })
            }, uniquingKeysWith: { first, _ in first })
    }
}

extension HomeRow {
    /// Unique among a Home's rows: one of each kind but occasion, one of those per occasion.
    public var key: String { "\(kind.rawValue) \(occasion?.id.description ?? "")" }
    public var items: [Item] { entries.compactMap(\.item) }
    public var videos: [YouTubeVideo] { entries.compactMap(\.video) }
    public var stations: [Station] { entries.compactMap(\.station) }
    /// Continue watching's titles and videos, in its order.
    public var resumables: [Resumable] {
        entries.compactMap { entry in entry.video.map(Resumable.video) ?? entry.item.map(Resumable.item) }
    }
}

/// Home as the server decides it for the active profile. The last answer
/// for a profile on a server is kept with the account's other kept values
/// and shows at once, then the server's next answer replaces it. Each
/// answer shows under the replica's newer watch states, so a change made
/// here shows before the server has it.
@MainActor
@Observable
public final class HomeModel {
    public private(set) var rows: [HomeRow] = []
    /// The server has answered or failed since the profile's rows were first drawn, so empty rows are an empty Home.
    public private(set) var loaded = false
    /// The rows are as a launch shows them, which its splash waits on: the
    /// server has answered or failed, or kept rows have waited `patience` for it.
    public var settled: Bool { loaded || overdue }
    private var overdue = false
    @ObservationIgnored private var profileId: UID?
    /// Counts loads, so only the latest one's rows land.
    @ObservationIgnored private var loads = 0
    /// Until the latest full load's answer shows, a watch change loads Home whole, so it never drops that answer.
    @ObservationIgnored private var whole = true
    @ObservationIgnored private let patience: Duration

    public init(patience: Duration = LaunchPace.fresh) { self.patience = patience }

    /// The rows a watch-state change moves.
    nonisolated static let watchRows: [HomeRowKind] = [.continueWatching, .nextUp, .onNow]

    /// The items, videos, playlists and collections the rows show, which a
    /// watch change naming one reloads the watch rows for at once.
    public var shown: Set<UID> {
        Set(
            rows.flatMap(\.entries).flatMap { entry in
                [entry.item?.id, entry.video?.id, entry.playlist?.id, entry.collection?.id].compactMap { $0 }
            })
    }

    /// Draws the profile's kept answer, then asks the server for Home on
    /// the device's calendar day. An answer that does not come, or does not
    /// read, leaves the kept rows showing; one that does not read goes to
    /// the server's Logs. True once the server's answer shows.
    @discardableResult
    public func load(
        _ catalog: CatalogModel, server: ServerEndpoint, now: Date = Date(), timeZone: TimeZone = .current
    ) async -> Bool {
        loads += 1
        let mine = loads
        whole = true
        let (replica, profile) = (catalog.replica, catalog.profileId)
        if profileId != profile { (profileId, rows, loaded, overdue) = (profile, [], false, false) }
        let key = AppModel.keptHome(server, profile)
        let kept = await Self.kept(key, replica)
        let shown = await Self.merged(Self.arranged(kept, profile, replica), profile, replica)
        guard mine == loads else { return false }
        rows = shown
        if !shown.isEmpty, !settled {
            Task { [patience] in
                try? await Task.sleep(for: patience)
                if profileId == profile { overdue = true }
            }
        }
        let fresh: Home
        do {
            fresh = try await catalog.client.getHome(
                path: .init(profileId: profile), query: .init(date: OccasionsModel.day(now, in: timeZone))
            ).ok.body.json
        } catch {
            ErrorReporter.reportUndecoded(error, at: "HomeModel.load")
            if mine == loads, !Task.isCancelled { loaded = true }
            return false
        }
        await Self.keep(fresh, as: key, replica)
        let next = await Self.merged(fresh.rows, profile, replica)
        guard mine == loads, !Task.isCancelled else { return false }
        (rows, loaded, whole) = (next, true, false)
        return true
    }

    /// Asks the server again for the watch rows alone, or those of them
    /// `only` names, and puts them in place of those shown and kept; a full
    /// `load` instead until one has shown. True once they show.
    @discardableResult
    public func reloadWatchRows(
        _ catalog: CatalogModel, server: ServerEndpoint, only: [HomeRowKind]? = nil, now: Date = Date(),
        timeZone: TimeZone = .current
    ) async -> Bool {
        let kinds = only ?? Self.watchRows
        if whole { return await load(catalog, server: server, now: now, timeZone: timeZone) }
        loads += 1
        let mine = loads
        let (replica, profile) = (catalog.replica, catalog.profileId)
        guard profileId == profile else { return false }
        let fresh: Home
        do {
            fresh = try await catalog.client.getHome(
                path: .init(profileId: profile),
                query: .init(date: OccasionsModel.day(now, in: timeZone), rows: kinds)
            ).ok.body.json
        } catch {
            ErrorReporter.reportUndecoded(error, at: "HomeModel.reloadWatchRows")
            return false
        }
        let order = await Self.order(profile, replica)
        let key = AppModel.keptHome(server, profile)
        await Self.keepPatched(kinds, with: fresh.rows, order: order, as: key, replica)
        let next = await Self.merged(fresh.rows, profile, replica)
        guard mine == loads, !Task.isCancelled else { return false }
        rows = Self.patched(rows, with: next, kinds: kinds, order: order)
        return true
    }

    /// `rows` with each row of `kinds` as `fresh` has it: replaced, added
    /// where `order` places its kind, or gone when `fresh` has none.
    nonisolated static func patched(
        _ rows: [HomeRow], with fresh: [HomeRow], kinds: [HomeRowKind], order: [HomeRowKind]
    ) -> [HomeRow] {
        let place = { (kind: HomeRowKind) in order.firstIndex(of: kind) ?? order.count }
        var out = rows.filter { !kinds.contains($0.kind) }
        for row in fresh where kinds.contains(row.kind) {
            out.insert(row, at: out.firstIndex { place($0.kind) > place(row.kind) } ?? out.endIndex)
        }
        return out
    }

    /// The kept answer's rows. This and the next two read, decode, patch and
    /// encode the whole answer, so they are nonisolated to stay off the main actor.
    private nonisolated static func kept(_ key: String, _ replica: Replica) async -> [HomeRow] {
        replica.kept(key).flatMap { try? DownloadStore.decoder.decode(Home.self, from: $0) }?.rows ?? []
    }

    private nonisolated static func keep(_ home: Home, as key: String, _ replica: Replica) async {
        if let data = try? DownloadStore.encoder.encode(home) { replica.keep(data, as: key) }
    }

    /// The kept answer with its rows of `kinds` as `fresh` has them; none kept stays none.
    private nonisolated static func keepPatched(
        _ kinds: [HomeRowKind], with fresh: [HomeRow], order: [HomeRowKind], as key: String, _ replica: Replica
    ) async {
        guard let kept = replica.kept(key).flatMap({ try? DownloadStore.decoder.decode(Home.self, from: $0) }) else {
            return
        }
        let rows = patched(kept.rows, with: fresh, kinds: kinds, order: order)
        await keep(Home(rows: rows), as: key, replica)
    }

    /// Continue watching, then the profile's Home rows in its order; the
    /// default order when the replica cannot say.
    private static func order(_ profile: UID, _ replica: Replica) async -> [HomeRowKind] {
        let kinds =
            (try? await replica.read { db in try HomeRowSetting.read(db, profiles: [profile])[profile] ?? [] })
            .map { $0.compactMap { HomeRowKind(rawValue: $0.kind.rawValue) } } ?? []
        return [.continueWatching]
            + (kinds.isEmpty
                ? HomeRowSetting.KindPayload.allCases.compactMap { HomeRowKind(rawValue: $0.rawValue) } : kinds)
    }

    /// Kept rows as the profile's Home row settings in the replica have
    /// them, this device's unsent edit among them: a kind turned off left
    /// out, the rest in its order after Continue watching.
    private static func arranged(_ rows: [HomeRow], _ profile: UID, _ replica: Replica) async -> [HomeRow] {
        guard
            let settings = try? await replica.read({ db in
                (try HomeRowSetting.read(db, profiles: [profile])[profile] ?? []).map { ($0.kind.rawValue, $0.enabled) }
            })
        else { return rows }
        let place = Dictionary(settings.enumerated().map { ($1.0, $0) }) { first, _ in first }
        let off = Set(settings.filter { !$0.1 }.map(\.0))
        // Continue watching has no place, so it stays first.
        return rows.filter { !off.contains($0.kind.rawValue) }.enumerated()
            .sorted {
                (place[$0.element.kind.rawValue] ?? -1, $0.offset) < (place[$1.element.kind.rawValue] ?? -1, $1.offset)
            }
            .map(\.element)
    }

    /// `rows` without the entries whose title or video the replica no
    /// longer shows the profile or whose title is of a kind this client does
    /// not know, and a row left with none; each title's
    /// watch state the replica's unless older, and each video's the
    /// replica's. A replica that cannot be read leaves them as they are.
    private static func merged(_ rows: [HomeRow], _ profile: UID, _ replica: Replica) async -> [HomeRow] {
        let ids = rows.flatMap(\.entries).compactMap { $0.item?.id ?? $0.video?.id }
        guard !ids.isEmpty,
            let read = try? await replica.read({ db in
                let list = ReplicaRows.json(ids)
                let seen = try UID.fetchSet(
                    db,
                    sql: "SELECT id FROM item WHERE id IN (SELECT unhex(value, '-') FROM json_each(?)) AND "
                        + ReplicaRows.seen("id"), arguments: [list, profile])
                let states = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM \(ReplicaRows.watchStateTable)
                        WHERE account_id = ? AND item_id IN (SELECT unhex(value, '-') FROM json_each(?))
                        """, arguments: [profile, list]
                ).map(ReplicaRows.watchState)
                return (seen, Dictionary(uniqueKeysWithValues: states.map { ($0.itemId, $0) }))
            })
        else { return rows }
        let (seen, states) = read
        return rows.compactMap { row in
            var row = row
            row.entries = row.entries.compactMap { entry in
                var entry = entry
                if let item = entry.item {
                    let id = item.id
                    guard seen.contains(id), item.kind.isKnown else { return nil }
                    if let state = states[id], state.changedAt >= entry.watchState?.changedAt ?? .distantPast {
                        entry.watchState = state
                    }
                } else if let id = entry.video?.id {
                    guard seen.contains(id) else { return nil }
                    if let state = states[id], var video = entry.video {
                        video.watched = state.watched
                        video.positionMs = state.positionMs
                        video.lastPlayedAt = state.lastPlayedAt
                        let step = WatchStep.title(
                            watched: video.watched, positionMs: video.positionMs, durationMs: video.durationMs)
                        video.setWatchStep(percent: step.percent)
                        entry.video = video
                    }
                }
                return entry
            }
            return row.entries.isEmpty ? nil : row
        }
    }
}

/// What Home loads for: a change of any part asks for it again.
struct HomeCause: Equatable {
    var profile: UID
    var library: Int
    var household: Int
    var also: AnyHashable
    var inView: Bool
    var days: Int

    /// Only the libraries or the profiles moved since `old`, as each commit of a sync's burst moves them.
    func paced(after old: HomeCause) -> Bool {
        var moved = old
        (moved.library, moved.household) = (library, household)
        return moved == self
    }
}

/// Asks for Home again when it appears, the profile changes, the replica's
/// libraries or profiles change, `also` changes, the app returns to the
/// foreground and the local day turns over; a change of the libraries or
/// profiles alone asks a second after the last of its burst. A watch change
/// asks for the watch rows alone once Home has shown, else for all of it: at
/// once for one naming what Home shows, paced as `WatchPace` paces a list for
/// any other. A stations commit, or a program of a station Home shows
/// starting or ending, asks for the On now row alone. While a player covers
/// Home, any of these asks once, as it is uncovered.
private struct HomeReload: ViewModifier {
    let home: HomeModel
    let catalog: CatalogModel
    let also: AnyHashable
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.playerCovers) private var covered
    @Environment(AppModel.self) private var app
    @State private var days = 0
    @State private var asked = 0
    /// The last cause to change was a commit of the libraries or the profiles.
    @State private var paced = false
    /// A cause changed while covered.
    @State private var owed = false

    func body(content: Content) -> some View {
        let live = app.live
        let cause = HomeCause(
            profile: catalog.profileId, library: live.library, household: live.household, also: also,
            inView: scenePhase != .background, days: days)
        content
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in days += 1 }
            .onChange(of: cause) { old, new in
                paced = new.paced(after: old)
                if covered { owed = true } else { asked += 1 }
            }
            .onChange(of: covered) {
                if !covered, owed { (owed, paced, asked) = (false, false, asked + 1) }
            }
            .onChange(of: home.rows.flatMap(\.stations), initial: true) { live.wake(after: $1) }
            .onChange(of: [live.stations, live.onAir]) {
                if covered { owed = true }
                guard !covered, scenePhase != .background, let server = app.endpoint else { return }
                Task { await home.reloadWatchRows(catalog, server: server, only: [.onNow]) }
            }
            .task(id: asked) {
                guard cause.inView, let server = app.endpoint else { return }
                // The burst's next commit starts this again.
                if paced { try? await Task.sleep(for: .seconds(1)) }
                guard !Task.isCancelled else { return }
                paced = false
                await home.load(catalog, server: server)
            }
            .rereadingOnWatch(naming: home.shown) {
                guard scenePhase != .background, let server = app.endpoint else { return }
                await home.reloadWatchRows(catalog, server: server)
            }
    }
}

extension View {
    public func reloadingHome(_ home: HomeModel, with catalog: CatalogModel, also: AnyHashable = 0) -> some View {
        modifier(HomeReload(home: home, catalog: catalog, also: also))
    }
}

extension HomeRowSetting.KindPayload {
    /// The row's name in Preferences, as Home titles it.
    public var label: String {
        switch self {
        case .nextUp: "Next up"
        case .onNow: "On now"
        case .occasion: "Occasions"
        case .recentlyAdded: "Recently added"
        case .newVideos: "New from your channels"
        case .unknown: ""
        }
    }
}

extension Account {
    /// Home's rows after Continue watching, which is always first and shown, in the profile's order; only
    /// the kinds this client knows.
    public var homeRowSettings: [HomeRowSetting] {
        (homeRows ?? HomeRowSetting.KindPayload.allCases.map { .init(kind: $0, enabled: true) }).filter(\.kind.isKnown)
    }
}

extension AppModel {
    public static let unknownHomeRows =
        "Home has a row this version of the app doesn’t know. Update the app to change Home’s rows."

    /// Saves the profile's Home rows with `change` made to them, here at once and offline too. Refused while
    /// the profile has a row of a kind this client does not know, which a save would drop.
    public func saveHomeRows(of profile: Account, _ change: (inout [HomeRowSetting]) -> Void) async throws {
        guard profile.homeRows?.allSatisfy(\.kind.isKnown) != false else { throw AppError.server(Self.unknownHomeRows) }
        var rows = profile.homeRowSettings
        change(&rows)
        try await savePreferences(for: profile, color: nil, hideKidsContent: nil, homeRows: rows)
    }
}
