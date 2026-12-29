import AVFoundation
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The model and its AVPlayer are built once per request, not on every
/// re-render of the browsing views behind it.
struct PlayerScreen: View {
    let request: PlayRequest
    let client: Client
    let endpoint: ServerEndpoint
    let profileId: UID
    let capabilities: SystemCapabilities
    /// Paused before this player opens its session.
    let music: RabbitEarsKit.MusicPlayer?
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @State private var model: PlayerModel?
    @State private var output: AVPlayerOutput?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model, let output { PlayerSurface(request: request, close: close, model: model, output: output) }
        }
        .task {
            let output = AVPlayerOutput()
            let model = PlayerModel(
                client: client, replica: catalog.replica, endpoint: endpoint, profileId: profileId,
                item: request.item, output: output, capabilities: capabilities, device: "Apple TV",
                playlistId: request.queue?.playlistId, index: request.queue?.playIndex,
                collectionId: request.queue?.collectionId)
            app.live.follow(model)
            self.output = output
            self.model = model
            await model.start(request, after: music)
        }
        .onDisappear { request.together?.detach() }
    }
}

extension PlayerSurface {
    enum Popup { case quality, subtitles }
    enum Focus: Hashable {
        case surface, skip, pill, subtitles, next
        case option(Int)
        case chapter(Int)
    }

    /// While in sync, play, pause and seek go to the other member too, and the model applies them here.
    var together: WatchTogetherModel? { request.together.synced }

    /// Skip Intro or Skip Credits while the playhead is in that segment.
    var skipLabel: String? { model.skipping.shown?.skipLabel }

    func play() {
        Task { await model.resume(together: together) }
    }

    /// A seek of the viewer's, then play: in Watch together the play is sent once the seek is.
    func play(fromMs ms: Int64) {
        model.seeked(toMs: ms)
        if let together {
            Task {
                await together.seek(toMs: ms)
                await model.resume(together: together)
            }
        } else {
            output.seek(toMs: ms)
            Task { await model.resume() }
        }
    }

    func pause() {
        if let together { Task { await together.pause() } } else { output.pause() }
        Task { await model.reportPosition() }
    }
}

extension EnvironmentValues {
    /// The system's Now Playing and transport, which the app makes once.
    @Entry var nowPlayingCenter: SystemNowPlayingCenter?
}

/// The remote's Play/Pause for the video, whether it comes as a press or,
/// while the app holds the system's transport, through it; and that
/// transport, published while the player shows.
struct VideoCenter: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(CatalogModel.self) private var catalog
    @Environment(\.nowPlayingCenter) private var center
    let request: PlayRequest
    let model: PlayerModel
    let output: AVPlayerOutput
    let toggle: () -> Void
    /// Brings the controls up, as a skip on the remote does.
    let poke: () -> Void

    func body(content: Content) -> some View {
        content.onPlayPauseCommand { PlayKey.shared.press(toggle) }.coversPlayKey().task {
            guard let center else { return }
            let together = request.together.synced
            await center.showVideo(
                nowPlaying, output: output, toggle: { PlayKey.shared.press(toggle) },
                seek: { model.seek(toMs: $0, together: together) },
                skip: { seconds in
                    model.seek(toMs: output.positionMs + Int64(seconds * 1000), together: together)
                    poke()
                })
        }
    }

    private func nowPlaying() -> NowPlayingInfo {
        VideoTransport(back: app.skipBack, forward: app.skipForward).nowPlaying(
            title: catalog.catalog.playerTitle(request.item, edition: request.queue?.editionName),
            subtitle: Catalog.playerSubtitle(request.item), itemId: request.item.id, durationMs: output.durationMs,
            output: output)
    }
}
