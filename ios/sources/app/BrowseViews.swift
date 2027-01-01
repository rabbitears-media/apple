import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A page in a tab's stack.
enum Route: Hashable {
    case item(Item.ID)
    case person(Person.ID)
    case search
    case youtubeSearch
    case album(UID)
    case artist(UID)
    case playlist(UID)
    case collection(UID)
    case occasion(ActiveOccasion)
    case channel(UID)
    case video(UID)
    case station(UID)
    case preferences
    case requests
    case request(RequestKey)
}

extension Route {
    /// What a Resume's Details opens: the entry itself, an episode rather than its show.
    init(details entry: Resumable) {
        switch entry {
        case .item(let item): self = .item(item.id)
        case .video(let video): self = .video(video.id)
        }
    }
}

/// Navigation shared by every browsing view: each tab's stack and what is playing.
@MainActor
@Observable
final class Browser: VideoBrowser {
    var section = LibraryTab.home
    var paths: [LibraryTab: [Route]] = [:]
    /// One video player at a time, so what starts replaces one set aside in picture in picture.
    var playing: PlayRequest? {
        didSet { if playing != nil, tuning != nil { tuning = nil } }
    }
    var showingNowPlaying = false
    /// The movies or tv station playing in its own player, in place of `playing`.
    var tuning: Station? {
        didSet { if tuning != nil, playing != nil { playing = nil } }
    }
    /// The player is set aside, still playing, while picture in picture shows it.
    var pictureInPicture = false
    var editingStation: StationEditRequest?
    var smartRules: SmartRulesRequest?
    /// The rule editor a new list's Create with Smart on leads to, shown once its sheet is gone.
    var smartNext: SmartRulesRequest?
    /// A refusal to show in an alert, as deleting a playlist a station plays.
    var alert: String?
    /// Rises for a change made here, so the views showing it read it again; a change heard from the server
    /// moves `LiveFeed` counts instead, which each screen follows for what it shows.
    var revision = 0

    /// Choosing the tab in view again goes back to its first page; another tab shows where it was left.
    func choose(_ next: LibraryTab) { if next == section { paths[next] = [] } else { section = next } }

    func path(_ section: LibraryTab) -> Binding<[Route]> {
        Binding(get: { self.paths[section, default: []] }, set: { self.paths[section] = $0 })
    }

    func open(_ item: Item) { paths[section, default: []].append(.item(item.id)) }
    func showSmartNext() {
        guard let next = smartNext else { return }
        smartNext = nil
        smartRules = next
    }
    func replace(with item: Item) { replace(with: .item(item.id)) }
    func replace(with route: Route) { paths[section, default: []].replaceTop(with: route) }
    func open(person id: Person.ID) { paths[section, default: []].append(.person(id)) }
    func open(_ route: Route) { paths[section, default: []].append(route) }

    /// Every library is searched at once, but YouTube's own search filters its videos.
    func search() { open(section == .youtube ? .youtubeSearch : .search) }
}

/// Follows the server's live events while the app is in view, loads again
/// what each says has changed, and shows the app's brief notices.
struct LiveUpdates: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let catalog: CatalogModel?
    let services: Services?

    func body(content: Content) -> some View {
        content
            .task(id: "\(catalog.map { ObjectIdentifier($0).hashValue } ?? 0)/\(scenePhase == .background)") {
                await model.followLive(catalog, inView: scenePhase != .background)
            }
            // Back in view, the downloads catch up: watch changes made offline go up, then what is new comes down.
            .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .background)") {
                guard scenePhase != .background, let profile = model.activeProfile?.id else { return }
                await model.downloads?.sync(profile: profile)
            }
            .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .background)") {
                await model.followWatchTogethers(inView: scenePhase != .background)
            }
            // Requests goes on and off by a household event, which a replica change does not carry.
            .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .background)") {
                await model.followHousehold(inView: scenePhase != .background)
            }
            // Nothing shows the music's time out of view, as with the screen locked. The clock is the output
            // in play's, which casting changes.
            .task(
                id: "\(services.map { ObjectIdentifier($0.player.clock).hashValue } ?? 0)/\(scenePhase == .background)"
            ) {
                services?.player.clock.quiet = scenePhase == .background
            }
            // A playlist's tile and page show how much of it is watched.
            .rereadingOnWatch { await services?.playlists.load() }
            // Each screen follows the changes of what it shows; this holds behind a player and catches up once.
            .loading(on: model.live.playlists, initial: false) { Task { await services?.playlists.load() } }
            .overlay(alignment: .bottom) {
                if let notice = model.live.notice {
                    Text(notice).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16)
                        .frame(height: 38).background(.black.opacity(0.8), in: .capsule).padding(.bottom, 96)
                }
            }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var prompt = DownloadPrompt()
    @State private var catalog: CatalogModel?
    @State private var services: Services?
    @State private var browser = Browser()
    @State private var layout = ShellLayout.phone
    @State private var sidebarApplied = SidebarShown.Applied()

    var body: some View {
        Group {
            if let catalog, let services {
                tabs(catalog, services).smartRulesSheet(browser: browser, services: services)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if browser.playing == nil && browser.tuning == nil { TogetherBannerView(browser: browser) }
                    }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.activeProfile?.id) {
            // CarPlay may have made this profile's services already; the context shares them.
            guard let client = model.client, let sync = model.sync, let profile = model.activeProfile,
                let nextServices = await AppContext.shared.services(for: profile.id)
            else { return }
            let next = CatalogModel(
                client: client, replica: sync.replica, queue: sync.queue, profileId: profile.id,
                hidingKids: profile.hideKidsContent == true)
            catalog = next
            services = nextServices
            async let load: Void = next.load()
            async let collections: Void = nextServices.collections.load()
            await nextServices.playlists.load()
            await load
            await collections
        }
        // Hide kids' content, changed here or on another device, changes what the server lists.
        .onChange(of: model.activeProfile?.hideKidsContent == true) {
            Task {
                await catalog?.profileChanged(model.activeProfile)
                await services?.collections.load()
                await services?.playlists.load()
            }
        }
        // The libraries a server has decide the tabs: asked on sign-in, a profile's change and return to the app.
        // The profile is read again then too, for a Hide kids' content changed on another device.
        .task(id: "\(model.activeProfile?.id.description ?? "")/\(scenePhase == .background)") {
            guard scenePhase != .background else { return }
            await model.reload()
            await model.loadLibrarySections()
        }
        .onGeometryChange(for: Double.self) {
            $0.size.width
        } action: { width in
            layout = ShellLayout(pad: UIDevice.current.userInterfaceIdiom == .pad, width: width)
        }
        .environment(\.shellLayout, layout)
        .onChange(of: "\(layout)/\(model.librarySections)/\(services?.playlists.playlists.map(\.id) ?? [])") {
            browser.section = browser.section.kept(
                layout, sections: model.librarySections,
                playlists: Set(services?.playlists.playlists.map(\.id) ?? []))
        }
        .modifier(LiveUpdates(catalog: catalog, services: services)).launchReports(catalog)
        // Outside LiveUpdates, whose playlists follower is behind the player too. Now Playing covers the tabs as a
        // player does; nothing inside it reads this.
        .environment(
            \.playerCovers,
            (browser.playing != nil || browser.tuning != nil) && !browser.pictureInPicture || browser.showingNowPlaying
        )
        // A link's details replace a player that covers them.
        .followingLinks(catalog, browser: browser) { item in
            (browser.playing, browser.tuning) = (nil, nil)
            browser.open(item)
        }
        .downloadPrompt(prompt, store: model.downloads)
        .onDisappear { Task { await services?.stop() } }
    }

    private func tabs(_ catalog: CatalogModel, _ services: Services) -> some View {
        let playlists = layout.wide ? services.playlists.playlists : []
        return TabView(selection: Binding(get: { browser.section }, set: browser.choose)) {
            ForEach(LibraryTab.tabs(layout, sections: model.librarySections)) { section in
                Tab(value: section) {
                    stack(section, catalog)
                } label: {
                    Label(section.title, lucide: section.icon)
                }
            }
            if !playlists.isEmpty {
                TabSection("Playlists") {
                    ForEach(playlists, id: \.id) { playlist in
                        Tab(value: LibraryTab.playlist(playlist.id)) {
                            stack(.playlist(playlist.id), catalog)
                        } label: {
                            Text(playlist.name)
                        }
                        .tabPlacement(.sidebarOnly)
                    }
                }
                .tabPlacement(.sidebarOnly)
            }
        }
        .modifier(PadSidebar())
        .tabViewBottomAccessory(isEnabled: services.player.current != nil || services.player.station != nil) {
            MiniPlayer(player: services.player) { browser.showingNowPlaying = true }
        }
        .titleMenuHost()
        .environment(browser)
        .environment(services)
        .fullScreenCover(isPresented: $browser.showingNowPlaying) {
            NowPlayingView(player: services.player).environment(browser).environment(services)
                .environment(\.shellLayout, layout)
        }
        .overlay { PlayerOverlay(browser: browser, catalog: catalog, music: services.player) }
        .sheet(item: $browser.editingStation) { request in
            StationEditor(request: request).environment(browser).environment(services)
        }
        .alert(
            browser.alert ?? "",
            isPresented: Binding(get: { browser.alert != nil }, set: { if !$0 { browser.alert = nil } })
        ) {
            Button("OK") {}
        }
        .onChange(of: browser.playing == nil && browser.tuning == nil) { _, free in
            // Video and music share one speaker, receiver and the system's transport; a video or station takes all.
            if free {
                services.player.attach(AppContext.shared.center)
                Task { await services.followCast() }
            } else {
                services.player.detach()
                Task { await services.player.pause() }
            }
        }
        .onChange(of: Casting.shared.receiver.map(ObjectIdentifier.init)) {
            guard browser.playing == nil && browser.tuning == nil else { return }
            Task { await services.followCast() }
        }
    }

    private func stack(_ section: LibraryTab, _ catalog: CatalogModel) -> some View {
        NavigationStack(path: browser.path(section)) {
            root(section, catalog)
                .navigationDestination(for: Route.self) { destination($0).environment(catalog) }
        }
        .sidebarShown(layout == .sidebar, applied: sidebarApplied)
    }

    private func root(_ section: LibraryTab, _ catalog: CatalogModel) -> some View {
        Group {
            if catalog.loaded {
                Group {
                    if let error = catalog.error, catalog.catalog.items.isEmpty {
                        ContentUnavailableView {
                            Label("Can’t load the library", lucide: .wifiOff, size: 48)
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Try again") { Task { await catalog.load() } }.buttonStyle(SecondaryButtonStyle())
                        }
                        .barTitle(section.title)
                    } else {
                        switch section {
                        case .home: HomeView().barTitle(section.title)
                        case .tv: GridView(kind: .show)
                        case .movies: GridView(kind: .movie)
                        case .music: MusicView()
                        case .youtube: YouTubeScreen()
                        case .stations: StationsGuide()
                        case .playlist(let id): PlaylistView(id: id)
                        }
                    }
                }
                .environment(catalog)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .barTitle(section.title)
            }
        }
        .background(Theme.ground)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        // Keyed by its id, so a page replaced in place starts empty instead of showing the last one's details.
        case .item(let id): DetailView(id: id).id(id)
        case .person(let id): PersonView(id: id)
        case .search: SearchView()
        case .youtubeSearch: YouTubeSearchView()
        case .album(let id): AlbumView(id: id)
        case .artist(let id): ArtistView(id: id)
        default: libraryDestination(route)
        }
    }

    @ViewBuilder
    private func libraryDestination(_ route: Route) -> some View {
        switch route {
        case .playlist(let id): PlaylistView(id: id)
        case .collection(let id): CollectionView(id: id)
        case .occasion(let occasion): OccasionView(occasion: occasion)
        case .channel(let id): ChannelView(id: id)
        case .video(let id): VideoView(id: id).id(id)
        case .station(let id): StationView(id: id)
        case .preferences: PreferencesView()
        default: RequestsDestination(route: route)
        }
    }
}

/// Search and profile, each in its own glass, last in a view's toolbar so they keep their places
/// whatever trailing items the view declares before it. With the sidebar, the profile is at its foot.
struct BrowseToolbar: ToolbarContent {
    @Environment(\.shellLayout) private var layout
    var search = true

    var body: some ToolbarContent {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        if search {
            ToolbarItem(placement: .topBarTrailing) { SearchButton() }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        if layout != .sidebar {
            ToolbarItem(placement: .topBarTrailing) { ProfileMenu() }
        }
    }
}

extension View {
    /// A library page's bar: its title at the leading edge, then Select where the page selects,
    /// search and profile.
    func barTitle(_ title: String) -> some View { modifier(BarTitle(title: title)) }
}

private struct BarTitle: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Selection.self) private var selection: Selection?
    @Environment(\.selectKind) private var kind
    let title: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(title).font(.largeTitle.bold()).fixedSize().accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                // Gone while selecting: the selection bar's Done ends it.
                if let selection, selection.offersSelect(kind, adult: app.activeProfile?.kind == .adult) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Select", lucide: .circleCheck) { selection.begin() }
                    }
                }
                BrowseToolbar()
            }
    }
}
