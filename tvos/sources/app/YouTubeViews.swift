import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

let videoColumns = Array(repeating: GridItem(.fixed(410), spacing: 40, alignment: .top), count: 4)

struct YouTubeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(Sections.self) private var sections
    @Environment(\.sectionShown) private var shown
    @Environment(\.playerCovers) private var covered
    /// A stored Unwatched reads as Videos.
    @AppStorage(SavedTab.youTube) private var stored = YouTubeTab.videos
    /// Playlists or Stations in place of the board's tabs.
    @State private var lists: YouTubeView?
    @State private var stations: [Station]?

    private var tab: YouTubeTab { stored.tab }

    private var board: YouTubeBoard? { sections.youTube }

    private var list: LibraryList { tab == .channels ? .channels : .videos }

    var body: some View {
        let filters = app.filters(list)
        let (sort, reversed) = (app.sort(list), app.reversed(list))
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                ViewTabs(
                    options: YouTubeView.views(playlists: playlists.offersView(.youtube)), label: \.title,
                    selection: view
                ) {
                    ListMenus(
                        caption: caption(filters), list: lists == nil ? list : nil,
                        choices: (board?.channels ?? []).map(ListChoice.init))
                }
                switch lists {
                case .playlists: PlaylistTiles(kind: .youtube)
                case .stations: StationTiles(kind: .youtube, list: $stations)
                default: content(filters)
                }
            }
            .padding(EdgeInsets(top: shellTop + 8, leading: 80, bottom: 60, trailing: 80))
        }
        .scrollClipDisabled()
        .task(id: listing) {
            if stored != tab { stored = tab }
            let board = sections.youTube
            if sections.listed[.youTube] == nil {
                Task {
                    await board.loadChannels(
                        sort: YouTubeChannelSort(app.sort(.channels)), reversed: app.reversed(.channels))
                }
            }
            guard sections.listed[.youTube] != listing else { return }
            sections.heard[.youTube] = cause
            await board.load(tab, sort: sort, reversed: reversed, filters: filters)
            if !Task.isCancelled { sections.listed[.youTube] = listing }
        }
        // A change made here or the library's refreshes the rows in place; the focused tile stays.
        .task(id: "\(cause)/\(shown && !covered)") {
            if sections.fresh(.youTube, shown: shown && !covered, cause: cause) {
                await sections.youTube.refresh(tab, sort: sort, reversed: reversed)
            }
        }
        // So does a watch change: paced while the rows' order, membership or counts follow watch state.
        .rereadingOnWatch(
            app.followsWatch(list), naming: app.followsWatch(list) ? [] : Set((board?.videos?.items ?? []).map(\.id))
        ) { await board?.refresh(tab, sort: sort, reversed: reversed) }
    }

    /// The tab, sort and filters in view, so a new one reads the board again.
    private var listing: String {
        "\(tab.rawValue)/\(app.sort(list).rawValue)/\(app.reversed(list))/\(app.filters(list).hashValue)"
    }

    private var cause: String { "\(browser.returns)/\(app.live.library)/\(app.live.favorites)" }

    private var view: Binding<YouTubeView> {
        Binding(
            get: { lists ?? .board(tab) },
            set: { chosen in
                if case .board(let tab) = chosen {
                    (stored, lists) = (tab, nil)
                } else {
                    lists = chosen
                }
            })
    }

    private func caption(_ filters: ListFilters) -> String {
        switch lists {
        case .playlists: Format.count(playlists.playlists(.youtube).count, "playlist")
        case .stations: StationTiles.count(stations)
        default: board?.caption(tab, filters: filters) ?? ""
        }
    }

    @ViewBuilder
    private func content(_ filters: ListFilters) -> some View {
        switch tab {
        case .videos, .unwatched:
            let videos = board?.videos?.items ?? []
            if board?.videos?.done == true && videos.isEmpty {
                Text(filters.isEmpty ? "No videos yet." : "No videos match.").font(.system(size: 30))
                    .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity).padding(80)
            }
            LazyVGrid(columns: videoColumns, alignment: .leading, spacing: 50) {
                ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                    VideoTile(video: video)
                        .onAppear { if index >= videos.count - 8 { Task { await board?.videos?.loadMore() } } }
                }
            }
            .focusSection()
        case .channels:
            LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
                ForEach(board?.channels.matching(filters) ?? [], id: \.id) { ChannelTile(channel: $0) }
            }
            .focusSection()
        }
    }
}

struct VideoTile: View {
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CollectionsModel.self) private var collections
    let video: YouTubeVideo
    /// A channel's own screen leaves its name out of every tile.
    var showsChannel = true
    /// Next up's playlist, which its Play plays in and whose line replaces the channel's.
    var container: HomeEntry?
    /// A Search result, whose Play plays it with nothing after.
    var alone = false

    var body: some View {
        Button {
            browser.open(.video(video.id))
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(id: video.id, aspect: 16 / 9, placeholder: .video)
                    .overlay(alignment: .topTrailing) {
                        WatchDot(step: video.watchStep)
                    }
                    .overlay(alignment: .bottom) {
                        if let progress = video.progress { ProgressBar(value: progress).padding(14) }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                    Text(container?.containerLine ?? Format.video(video, inChannel: !showsChannel))
                        .font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(CardButtonStyle())
        .videoMenu(
            VideoMenu(model: catalog, app: app, browser: browser, video: video), here: showsChannel ? [] : [.channel],
            play: menuPlay)
    }

    /// With Next up's playlist, its menu's Play, and so the Play key, plays in it; from Search, alone.
    private var menuPlay: (() -> Void)? {
        if alone { return { browser.play(video, alone: true) } }
        guard container != nil else { return nil }
        return playInContainer
    }

    private func playInContainer() {
        guard let container else { return }
        Task {
            if let queue = await container.queue(playlists: playlists, collections: collections) {
                browser.play(queue)
            } else {
                browser.play(video)
            }
        }
    }
}

/// Select opens the channel; the Play key plays what its page's Play does.
struct ChannelTile: View {
    @Environment(Browser.self) private var browser
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    let channel: YouTubeChannel
    /// A Search result, whose Play plays its video with nothing after.
    var alone = false

    var body: some View {
        Button {
            browser.open(.channel(channel.id))
        } label: {
            VStack(spacing: 14) {
                ArtBlock(id: channel.id, radius: 130, placeholder: .channel).frame(width: 220)
                    .overlay(alignment: .topTrailing) { WatchDot(step: catalog.catalog.watchStep(channel: channel.id)) }
                Text(channel.title).font(.system(size: 28, weight: .semibold)).lineLimit(1)
                Text("\(channel.videoCount) videos")
                    .font(.system(size: 26)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .playsOnPlayKey(play)
        .buttonStyle(CardButtonStyle())
    }

    private func play() {
        Task {
            if let video = try? await app.youTubeModel?.play(channel: channel.id) { browser.play(video, alone: alone) }
        }
    }
}

struct ChannelView: View {
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(CatalogModel.self) private var catalog
    let id: UID
    @State private var detail: ChannelDetail?
    @State private var videos = ChannelVideos()
    @State private var loaded = false
    @State private var together: WatchTogetherModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                if let detail {
                    header(detail)
                    VideoGrid(
                        title: "Videos", videos: videos.pager?.items ?? [], showsChannel: false,
                        more: { await videos.pager?.loadMore() })
                } else if loaded {
                    Text("Not available").font(.system(size: 34)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity).padding(80)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(80)
                }
            }
            .padding(Theme.safeArea)
        }
        .scrollClipDisabled()
        .revealsHeaderOnFocus()
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .loading(on: "\(id)/\(browser.returns)/\(app.live.library)") { await load() }
        .refreshingOnWatch(of: Set(videos.pager?.items.map(\.id) ?? [])) { await load() }
        .modifier(ContainerTogether(item: detail?.play.map(Item.init(video:)), together: $together))
    }

    private func load() async {
        let header = try? await app.youTubeModel?.channel(id)
        // The page shows once its first screenful has.
        if header != nil, let youTube = app.youTubeModel { await videos.load(id, sort: .newest, from: youTube) }
        detail = header
        loaded = true
    }

    private func header(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        return HStack(alignment: .top, spacing: 48) {
            ArtBlock(id: channel.id, radius: 120, placeholder: .channel).frame(width: 240)
            VStack(alignment: .leading, spacing: 0) {
                Text(channel.title).font(.system(size: 80, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                MetaLine(
                    parts: [
                        Format.count(channel.videoCount, "video"),
                        "\(channel.unwatchedCount) unwatched",
                        channel.lastVideoOn.map { "Last video \(Format.published($0))" } ?? "",
                    ]
                )
                .padding(.top, 4)
                TogetherActions(together: together) {
                    controls(detail).padding(.top, 28).focusSection()
                }
                if let overview = channel.overview {
                    Text(overview).font(.system(size: 28)).foregroundStyle(Theme.synopsis).lineLimit(3).padding(
                        .top, 28)
                }
            }
        }
        .headerFocusSection()
    }
}

extension ChannelView {
    /// Play plays the channel's `play`; Shuffle every video in the channel.
    private func controls(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        let adult = app.activeProfile?.kind == .adult
        return HStack(spacing: 24) {
            if let video = detail.play {
                Button {
                    browser.play(video)
                } label: {
                    Label(video.positionMs > 0 ? "Resume" : "Play", lucide: .playFilled)
                }
                .playsOnPlayKey { browser.play(video) }
                .buttonStyle(TVButtonStyle(primary: true))
            }
            ShuffleButton(enabled: videos.canShuffle) {
                Task {
                    let all = await videos.all().map(Item.init(video:))
                    browser.shuffle(all, downloads: app.downloads, profile: catalog.profileId)
                }
            }
            let step = catalog.catalog.watchStep(channel: channel.id)
            WatchedButton(step: step) {
                Task {
                    do {
                        try await app.youTubeModel?.setWatched(step.toggled, channel: channel.id)
                    } catch {
                        app.live.say(error.localizedDescription)
                    }
                    await load()
                }
            }
            FavoriteButton(id: channel.id)
            MoreButton(
                menu: MoreMenu(
                    subject: .channel, adult: adult, downloads: false, audience: channel.shownAudience.value1,
                    watchTogether: together?.canOpen == true
                ).sections,
                adding: AddTarget(itemIds: [channel.id], kind: .youtube)
            ) { choice in
                guard let audience = choice.audience else { return }
                Task {
                    do { try await app.youTubeModel?.setAudience(audience, channel: channel.id) } catch {
                        app.live.say(error.localizedDescription)
                    }
                    await load()
                }
            } perform: { entry in
                if entry == .watchTogether { Task { await together?.open() } }
            }
        }
    }
}

struct VideoGrid: View {
    let title: String
    let videos: [YouTubeVideo]
    var showsChannel = true
    /// Reads more of the videos, as the grid nears its end.
    var more: (() async -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(title).font(.system(size: 34, weight: .bold))
            LazyVGrid(columns: videoColumns, alignment: .leading, spacing: 50) {
                ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                    VideoTile(video: video, showsChannel: showsChannel)
                        .onAppear { if let more, index >= videos.count - 8 { Task { await more() } } }
                }
            }
        }
        .focusSection()
    }
}

extension Browser {
    /// The player knows a YouTube video as a movie.
    func play(
        _ video: YouTubeVideo, from positionMs: Int64? = nil, together: WatchTogetherModel? = nil, alone: Bool = false
    ) {
        guard together == nil || !watchesTogether(video.id) else { return }
        playing = PlayRequest(item: Item(video: video), positionMs: positionMs, together: together, alone: alone)
    }
}
