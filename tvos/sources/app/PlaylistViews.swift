import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Apple TV opens and plays playlists and never edits them.
struct PlaylistTiles: View {
    @Environment(PlaylistsModel.self) private var playlists
    let kind: PlaylistKind

    var body: some View {
        let mine = playlists.playlists(kind)
        if mine.isEmpty {
            Text("No playlists yet.").font(.system(size: 30)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity).padding(80)
        }
        LazyVGrid(columns: GridView.columns, alignment: .leading, spacing: 50) {
            ForEach(mine, id: \.id) { PlaylistTile(playlist: $0) }
        }
        .focusSection()
        .task { await playlists.load() }
    }
}

/// Select opens the playlist; the Play key plays it as its page's Play or Resume does.
struct PlaylistTile: View {
    @Environment(Browser.self) private var browser
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    @Environment(MusicPlayer.self) private var player
    let playlist: Playlist

    var body: some View {
        Button {
            browser.open(.playlist(playlist.id))
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtBlock(
                    id: playlist.artItemId ?? playlist.id, aspect: playlist.kind.aspect,
                    url: playlist.imageUrl, placeholder: .playlist
                )
                .overlay(alignment: .topTrailing) { catalog.catalog.watchStep(playlist).map { WatchDot(step: $0) } }
                .overlay(alignment: .bottomTrailing) {
                    StatusRow(marks: StatusMark.outward(shared: playlist.isShared, smart: playlist.marksSmart))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).font(.system(size: 28, weight: .semibold)).lineLimit(2)
                    Text(PlaylistText.summary(playlist)).font(.system(size: 26)).foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let shared = playlist.sharedBy {
                        Text(shared).font(.system(size: 26)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .playsOnPlayKey(play)
        .buttonStyle(CardButtonStyle())
    }

    /// Music from the top; anything else from the profile's place in it, else the top.
    private func play() {
        Task {
            let rows = await playlists.playOrder(of: playlist.id) ?? []
            if playlist.kind == .music {
                if !rows.songs.isEmpty {
                    await player.play(rows.songs, source: playlist.name, playlistId: playlist.id)
                }
                return
            }
            let order = PlayOrderRows(rows)
            let place =
                MenuSubject.playlist(playlist.kind).keepsProgress
                ? await catalog.place(in: .playlist(playlist.id), items: order.ids) : nil
            let index = ContainerPlay(place: place, titles: order.titles).index
            if let queue = await playlists.queue(playlist, at: index, item: place?.itemId) { browser.play(queue) }
        }
    }
}

/// A show or album is one row, played through the server's play order. A video playlist plays from the
/// profile's place in it, and marks the row that place is on.
struct PlaylistView: View {
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    @Environment(MusicPlayer.self) private var player
    @Environment(AppModel.self) private var app
    let id: UID
    @State private var entries: [PlaylistEntry]?
    @State private var rows: [PlayOrderRow] = []
    @State private var place: ContainerPlace?
    @State private var together: WatchTogetherModel?

    var body: some View {
        let playlist = playlists.playlists.first { $0.id == id }
        let order = PlayOrderRows(rows)
        let current = order.entry(at: place?.current)
        Group {
            if let playlist, let entries {
                HStack(alignment: .top, spacing: 80) {
                    summary(playlist, order).frame(width: 860, alignment: .leading)
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(entries, id: \.id) { entry in
                                row(entry, current: entry.id == current) { start(playlist, from: entry) }
                            }
                        }
                        .padding(.vertical, 20)
                    }
                    .scrollClipDisabled()
                    .focusSection()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(Theme.safeArea)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        // Again on a player's close.
        .loading(on: "\(id)/\(browser.returns)/\(app.live.playlists)") { await load() }
        // A smart playlist's rows may follow watch state; any other's place follows its items'.
        .rereadingOnWatch(smart, naming: smart ? [] : Set(PlayOrderRows(rows).ids).union([id])) { await load() }
        .modifier(ContainerTogether(item: playing(order), together: $together))
    }

    private var smart: Bool { playlists.playlists.first { $0.id == id }?.marksSmart == true }

    private func load() async {
        entries = await playlists.entries(of: id) ?? []
        rows = await playlists.playOrder(of: id) ?? []
        await loadPlace()
    }

    private func loadPlace() async {
        guard let kind = playlists.playlists.first(where: { $0.id == id })?.kind,
            MenuSubject.playlist(kind).keepsProgress
        else {
            place = nil
            return
        }
        place = await catalog.place(in: .playlist(id), items: PlayOrderRows(rows).ids)
    }

    /// What Play plays: the place's row, else the first.
    private func playing(_ order: PlayOrderRows) -> Item? {
        let index = ContainerPlay(place: place, titles: order.titles).index
        return order.items.indices.contains(index) ? order.items[index] : nil
    }

    private func summary(_ playlist: Playlist, _ order: PlayOrderRows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtBlock(
                id: playlist.artItemId ?? playlist.id, aspect: playlist.kind.aspect, radius: 16,
                url: playlist.imageUrl, placeholder: .playlist
            )
            .overlay(alignment: .bottomTrailing) { StatusRow(marks: StatusMark.outward(shared: playlist.isShared)) }
            .frame(width: 440)
            Text(playlist.name).font(.system(size: 72, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                .padding(.top, 28)
            if playlist.smart == true { SmartBadge().padding(.top, 12) }
            Text(PlaylistText.summary(playlist)).font(.system(size: 30)).foregroundStyle(Theme.secondary)
                .padding(.top, 8)
            if let shared = playlist.sharedBy {
                Text(shared).font(.system(size: 30)).foregroundStyle(Theme.secondary).padding(.top, 4)
            }
            TogetherActions(together: together) {
                controls(playlist, order).padding(.top, 28).focusSection()
            }
        }
    }

    private func controls(_ playlist: Playlist, _ order: PlayOrderRows) -> some View {
        let music = playlist.kind == .music
        let button = ContainerPlay(place: place, titles: order.titles)
        return HStack(spacing: 20) {
            if music || !order.rows.isEmpty {
                let play = {
                    if music {
                        start(playlist, from: nil)
                    } else {
                        self.play(playlist, at: button.index, item: place?.itemId)
                    }
                }
                Button(action: play) {
                    Label(button.label, lucide: .playFilled)
                }
                .playsOnPlayKey(play)
                .buttonStyle(TVButtonStyle(primary: true))
                if !music { PlaySpan(text: button.span) }
            }
            if music {
                ShuffleButton(enabled: !rows.songs.isEmpty) {
                    Task {
                        await player.play(rows.songs, source: playlist.name, playlistId: playlist.id, shuffled: true)
                    }
                }
            } else if let status = catalog.catalog.watchStep(playlist) {
                ShuffleButton(items: order.items, browser: browser, app: app, profile: catalog.profileId)
                WatchedButton(step: status) {
                    Task {
                        await catalog.setWatched(status.toggled, for: order.items)
                        await load()
                    }
                }
            }
            FavoriteButton(id: playlist.id)
            MoreButton(
                menu: MoreMenu(
                    subject: .playlist(playlist.kind), adult: app.activeProfile?.kind == .adult,
                    hasProgress: place?.resumes == true, downloads: false, watchTogether: together?.canOpen == true
                ).sections,
                adding: AddTarget(itemIds: music ? rows.songs.map(\.id) : order.ids, kind: playlist.kind)
            ) { entry in
                perform(entry, playlist, order)
            }
        }
    }

    private func perform(_ entry: MenuEntry, _ playlist: Playlist, _ order: PlayOrderRows) {
        let container = ProgressContainer.playlist(playlist.id)
        switch entry {
        case .startOverProgress:
            guard let first = order.ids.first else { return }
            Task {
                await catalog.startOver(container, first: first)
                if let queue = await playlists.queue(playlist, at: 0) { browser.play(queue, from: 0) }
                await loadPlace()
            }
        case .skipToNext:
            guard let index = place?.current, order.ids.indices.contains(index) else { return }
            let next = order.ids.indices.contains(index + 1) ? order.ids[index + 1] : nil
            Task {
                await catalog.skip(container, from: index, itemId: order.ids[index], next: next)
                await loadPlace()
            }
        case .clearProgress:
            Task {
                await catalog.clearProgress(container)
                await loadPlace()
            }
        case .watchTogether: Task { await together?.open() }
        default: break
        }
    }

    @ViewBuilder
    private func row(_ entry: PlaylistEntry, current: Bool, play: @escaping () -> Void) -> some View {
        if let song = entry.song {
            TrackRow(song: song, number: entry.position + 1, detail: song.artistName, action: play)
        } else {
            Button {
                if let page = PlaylistEntryPage(entry) { browser.open(Route(page)) } else { play() }
            } label: {
                HStack(spacing: 24) {
                    Group {
                        if current {
                            LucideGlyph(.playFilled, size: 30).foregroundStyle(Theme.amber)
                                .accessibilityLabel("Current")
                        } else {
                            Text("\(entry.position + 1)").foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 30)).frame(width: 56, alignment: .trailing)
                    let music = entry.album != nil || entry.artist != nil
                    let wide = entry.video != nil || entry.channel != nil
                    ArtBlock(
                        id: entry.artId, aspect: music ? 1 : wide ? 16 / 9 : 2 / 3, radius: 8,
                        collection: entry.kind == .collection,
                        placeholder: entry.kind == .collection ? .collection : wide ? .video : .playlist
                    )
                    .frame(width: music ? 72 : wide ? 128 : 56)
                    .overlay(alignment: .topTrailing) {
                        if let step = catalog.catalog.watchStep(entry) { WatchDot(step: step) }
                    }
                    .overlay(alignment: .bottom) {
                        if let progress = catalog.catalog.resumeProgress(entry) ?? entry.video?.progress {
                            ProgressBar(value: progress)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PlaylistText.title(entry)).font(.system(size: 32, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(current ? AnyShapeStyle(Theme.amber) : AnyShapeStyle(.primary))
                        Text(PlaylistText.detail(entry, catalog: catalog.catalog)).font(.system(size: 26))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 22).padding(.vertical, 18)
                .background(current ? Theme.amber.opacity(0.08) : .clear, in: .rect(cornerRadius: 14))
            }
            // Choosing it opens it; the Play key plays the playlist from it.
            .playsOnPlayKey(play)
            .buttonStyle(RowButtonStyle(radius: 14, scale: 1.02))
        }
    }

    /// From the top, or from an entry's row its Play starts, as `Catalog.start(ofEntry:in:)` picks; a video row's
    /// index moves the place.
    /// Playing stamps the playlist's last played time.
    private func start(_ playlist: Playlist, from entry: PlaylistEntry?) {
        if playlist.kind != .music {
            let index = entry.map { catalog.catalog.start(ofEntry: $0.id, in: PlayOrderRows(rows).rows) } ?? 0
            if let index { play(playlist, at: index, item: nil) }
            return
        }
        Task {
            guard let start = entry.map({ rows.start(of: $0.id) }) ?? 0 else { return }
            await player.play(rows.songs, from: start, source: playlist.name, playlistId: playlist.id)
        }
    }

    private func play(_ playlist: Playlist, at index: Int, item: UID?) {
        Task { if let queue = await playlists.queue(playlist, at: index, item: item) { browser.play(queue) } }
    }
}

extension Route {
    init(_ page: PlaylistEntryPage) {
        switch page {
        case .item(let id): self = .item(id)
        case .album(let id): self = .album(id)
        case .artist(let id): self = .artist(id)
        case .video(let id): self = .video(id)
        case .channel(let id): self = .channel(id)
        case .collection(let id): self = .collection(id)
        }
    }
}

extension PlaylistKind {
    /// Its art's shape: square covers, wide video stills, posters.
    var aspect: CGFloat {
        switch self {
        case .music: 1
        case .youtube: 16 / 9
        case .movies, .tv, .unknown: 2 / 3
        }
    }
}

extension Browser {
    /// Reuses the open cover, as Next episode does; later rows start at the top.
    func play(_ queue: VideoQueue) {
        playing = PlayRequest(
            id: playing?.id ?? UUID(), item: queue.current, editionId: queue.editionId,
            positionMs: playing.map { _ in 0 }, queue: queue)
    }
}
