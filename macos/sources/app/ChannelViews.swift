import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ChannelScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(Browser.self) private var browser
    let id: UID
    @State private var sort = YouTubeVideoSort.newest
    @State private var detail: ChannelDetail?
    @State private var videos = ChannelVideos()
    @State private var failed = false
    @State private var together: WatchTogetherModel?

    var body: some View {
        Group {
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(detail)
                        HStack {
                            Heading(text: "Videos")
                            Spacer()
                            Picker("Sort", selection: $sort) {
                                ForEach(YouTubeVideoSort.allCases, id: \.self) { Text($0.title) }
                            }
                            .fixedSize()
                        }
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .top)], spacing: 18
                        ) {
                            let loaded = videos.pager?.items ?? []
                            ForEach(loaded, id: \.id) { video in
                                VideoTile(video: video, showsChannel: false, here: [.channel])
                                    .onAppear {
                                        if video.id == loaded.last?.id { Task { await videos.pager?.loadMore() } }
                                    }
                            }
                        }
                    }
                    .padding(EdgeInsets(top: 18, leading: 22, bottom: 24, trailing: 22))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .pageTitle(detail.channel.title)
            } else if failed {
                ContentUnavailableView("Not available", lucide: .squareDashed)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .loading(on: "\(id)/\(sort.rawValue)/\(browser.revision)/\(app.live.library)") { await load() }
        // Sorted by plays, the order follows watch state.
        .rereadingOnWatch(sort == .played, naming: sort == .played ? [] : Set(videos.pager?.items.map(\.id) ?? [])) {
            await load()
        }
        // Watch together plays what Play does.
        .watchTogether(itemId: detail?.play?.id, model: $together) { position, session in
            if let video = detail?.play { browser.play(video, from: position, together: session) }
        }
    }

    private func load() async {
        let header = try? await app.youtubeModel?.channel(id)
        // The page shows once its first screenful has.
        if header != nil, let youTube = app.youtubeModel { await videos.load(id, sort: sort, from: youTube) }
        detail = header
        failed = header == nil
    }

    private func header(_ detail: ChannelDetail) -> some View {
        let channel = detail.channel
        let video = detail.play
        let step = catalog.catalog.watchStep(channel: channel.id)
        return HStack(alignment: .top, spacing: 24) {
            Art(id: channel.id, circle: true, placeholder: .channel).frame(width: 130)
            VStack(alignment: .leading, spacing: 14) {
                Text(channel.title).font(.system(size: 26, weight: .bold))
                HStack(spacing: 10) {
                    Text("\(channel.videoCount) videos")
                    if channel.unwatchedCount > 0 { Text("\(channel.unwatchedCount) unwatched") }
                    if let last = channel.lastVideoOn { Text("Last video \(Format.published(last))") }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                TogetherLobby(together: together)
                Flow {
                    ContainerPlayButtons(
                        label: (video?.positionMs ?? 0) > 0 ? "Resume" : "Play", playId: video?.id,
                        play: { if let video { browser.play(video) } },
                        shuffle: videos.pager?.items.isEmpty == false ? { shuffle() } : nil, together: together)
                    WatchedButton(step: step) {
                        Task {
                            do {
                                try await app.youtubeModel?.setWatched(step.toggled, channel: channel.id)
                            } catch {
                                app.live.say(error.localizedDescription)
                            }
                            browser.revision += 1
                        }
                    }
                    FavoriteButton(id: channel.id)
                    MoreButton {
                        ChannelMenu(channel: channel, together: together) { if let video { browser.play(video) } }
                    }
                    TogetherControl(together: together)
                }
                if let overview = channel.overview {
                    Text(overview).font(.system(size: 13)).foregroundStyle(Theme.synopsis)
                        .frame(maxWidth: 560, alignment: .leading)
                }
            }
        }
    }

    private func shuffle() {
        guard let profile = app.activeProfile?.id else { return }
        Task {
            let all = await videos.all()
            browser.shuffle(all.map(Item.init(video:)), downloads: app.downloads, profile: profile)
        }
    }
}
