import Foundation
import RabbitEarsAPI
import SwiftUI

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
/// any other. A stations commit, a second after the last of its burst, or a
/// program of a station Home shows starting or ending, at once, asks for the
/// On now row alone and arms the wake for the stations it shows again. While a
/// player covers Home or it is out of view, as under a pushed page, any of
/// these asks once, as it is uncovered or back; back with none of them, it
/// asks for nothing.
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
    /// A cause changed while covered or out of view.
    @State private var owed = false
    @State private var inView = false
    /// `asked` as of the last load the server answered, so coming back into view asks for nothing more.
    @State private var answered: Int?
    /// When `asked` last changed: a full load begun after it, as a watch change's, answers it as well.
    @State private var askedAt = ContinuousClock.now
    /// The On now reload a stations commit or a program change asked for, which the next one replaces.
    @State private var onNow: Task<Void, Never>?

    func body(content: Content) -> some View {
        let live = app.live
        let cause = HomeCause(
            profile: catalog.profileId, library: live.library, household: live.household, also: also,
            inView: scenePhase != .background, days: days)
        let away = covered || !inView
        content
            .onAppear { inView = true }
            .onDisappear { inView = false }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in days += 1 }
            .onChange(of: cause) { old, new in
                paced = new.paced(after: old)
                if away { owed = true } else { (asked, askedAt) = (asked + 1, .now) }
            }
            .onChange(of: away) {
                if !away, owed { (owed, paced, asked, askedAt) = (false, false, asked + 1, .now) }
            }
            .onChange(of: home.rows.flatMap(\.stations), initial: true) { live.wake(after: $1) }
            .onChange(of: [live.stations, live.onAir]) { old, new in
                if away { owed = true }
                guard !away, scenePhase != .background else { return }
                reloadOnNow(paced: new[1] == old[1], live: live)
            }
            .task(id: asked) {
                guard cause.inView, asked != answered, !(home.answeredFrom.map { $0 >= askedAt } ?? false),
                    let server = app.endpoint
                else { return }
                // The burst's next commit starts this again.
                if paced { try? await Task.sleep(for: .seconds(1)) }
                guard !Task.isCancelled else { return }
                paced = false
                if await home.load(catalog, server: server) { answered = asked }
            }
            .rereadingOnWatch(naming: home.shown) {
                guard scenePhase != .background, let server = app.endpoint else { return }
                await home.reloadWatchRows(catalog, server: server)
            }
    }
}

extension HomeReload {
    /// A stations commit is one of a burst, whose next commit replaces this one's wait; a program change reads at
    /// once.
    private func reloadOnNow(paced: Bool, live: LiveFeed) {
        guard let server = app.endpoint else { return }
        onNow?.cancel()
        onNow = Task {
            if paced { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            await home.reloadOnNow(catalog, server: server, live: live)
        }
    }
}

extension View {
    public func reloadingHome(_ home: HomeModel, with catalog: CatalogModel, also: AnyHashable = 0) -> some View {
        modifier(HomeReload(home: home, catalog: catalog, also: also))
    }
}
