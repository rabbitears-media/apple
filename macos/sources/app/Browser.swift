import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Navigation shared by every browsing view: the detail stack and what is playing.
@MainActor
@Observable
final class Browser: VideoBrowser {
    var history = NavigationHistory<Route>()
    var path: [Route] {
        get { history.path }
        set { history.path = newValue }
    }
    /// One video player at a time, so what starts replaces one set aside in picture in picture.
    var playing: PlayRequest? {
        didSet { if playing != nil, tuning != nil { tuning = nil } }
    }
    /// Rises for a change made here and a pull to refresh; a change heard from the server moves `LiveFeed`
    /// counts instead, which each screen follows for what it shows.
    var revision = 0
    var naming: PlaylistNameRequest?
    var deleting: Playlist?
    var sharing: Playlist?
    var imaging: ImageRequest?
    var smartRules: SmartRulesRequest?
    /// Whom each channel is for, which a video's menu away from its details shows.
    var channelMarks: [UID: Audience] = [:]
    /// The rule editor a name sheet's Create with Smart on leads to, shown once that sheet is gone.
    var smartNext: SmartRulesRequest?
    /// The movies or tv station playing in the player, in place of `playing`.
    var tuning: Station? {
        didSet { if tuning != nil, playing != nil { playing = nil } }
    }
    /// The player is set aside, still playing, while picture in picture shows it.
    var pictureInPicture = false
    /// A player over the window, which takes the window's navigation.
    var playerShown: Bool { (playing != nil || tuning != nil) && !pictureInPicture }
    /// Some of the app's window can be seen: not covered by other windows, minimized, on another Space or
    /// hidden with the app. True until AppKit first says otherwise.
    var visible = true
    var editingStation: StationEditRequest?
    /// The owner's station whose playlist just changed, for Reschedule now?
    var rescheduling: Station?
    /// A refusal to show in an alert.
    var alert: String?
    var showingShortcuts = false

    func open(_ item: Item) { path.append(.item(item.id)) }
    func showSmartNext() {
        guard let next = smartNext else { return }
        smartNext = nil
        smartRules = next
    }
    func replace(with item: Item) { replace(with: .item(item.id)) }
    func replace(with route: Route) { path.replaceTop(with: route) }
    func open(person id: Person.ID) { path.append(.person(id)) }
    func open(_ route: Route) { path.append(route) }

    /// Preferences, pushed like any page, unless it is already the page or a player covers the window.
    func openPreferences() {
        guard !playerShown, path.last != .preferences else { return }
        path.append(.preferences)
    }

    /// The Requests screen, pushed like any page, unless it is already the page or a player covers the window.
    func openRequests() {
        guard !playerShown, path.last != .requests else { return }
        path.append(.requests)
    }

    /// A title in Requests: the library's own page, else its page in Requests.
    func open(_ target: RequestTarget?) {
        switch target {
        case .library(let id): path.append(.item(id))
        case .page(let key): path.append(.requestTitle(key))
        case nil: break
        }
    }

    /// Back to where Requests was entered, as when requests are turned off.
    func leaveRequests() {
        guard let first = path.firstIndex(where: { $0 == .requests || $0.isRequestTitle }) else { return }
        path.removeSubrange(first...)
    }
}

extension Route {
    fileprivate var isRequestTitle: Bool {
        if case .requestTitle = self { true } else { false }
    }
}
