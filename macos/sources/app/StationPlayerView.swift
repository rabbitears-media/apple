import AVKit
import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension Browser {
    /// Tunes in: a music station in the music player, shown on Now playing; any other in the player.
    func tune(_ station: Station, music: RabbitEarsKit.MusicPlayer?, app: AppModel) {
        guard station.kind == .music else {
            tuning = station
            return
        }
        guard let music, let tuner = app.tuner(for: station) else { return }
        Task { await music.tune(tuner) }
        if path.last != .nowPlaying { path.append(.nowPlaying) }
    }
}

/// The full-window player tuned in to a movies or tv station. Nothing
/// pauses, seeks or skips; the station's clock decides what plays.
struct StationPlayerScreen: View {
    let station: Station
    let client: Client
    let replica: Replica
    let endpoint: ServerEndpoint
    let profileId: UID
    let capabilities: SystemCapabilities
    let pip: PictureInPicture
    let nowPlaying: any NowPlayingCenter
    /// Paused before this player opens its session.
    let music: RabbitEarsKit.MusicPlayer?
    let close: () -> Void
    @State private var model: PlayerModel?
    @State private var output: AVPlayerOutput?
    @State private var tuner: StationTuner?

    var body: some View {
        ZStack {
            Color.black
            if let model, let output, let tuner {
                StationSurface(
                    model: model, output: output, tuner: tuner, pip: pip, nowPlaying: nowPlaying, close: close)
            }
        }
        .ignoresSafeArea()
        .task {
            let output = AVPlayerOutput(player: pip.player)
            let model = PlayerModel(
                client: client, replica: replica, endpoint: endpoint, profileId: profileId, item: nil, output: output,
                capabilities: capabilities)
            let tuner = StationTuner(client: client, replica: replica, profileId: profileId, station: station)
            // The stream ending is the program ending: ask for what is on next.
            output.onEnd = { [weak model, weak tuner] in
                guard let model, let tuner else { return }
                Task { await model.programEnded(tuner) }
            }
            self.output = output
            self.model = model
            self.tuner = tuner
            await model.tune(tuner, after: music)
        }
        .onDisappear { Task { await model?.stop() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            tuner?.resume()
        }
    }
}

struct StationSurface: View {
    let model: PlayerModel
    let output: AVPlayerOutput
    let tuner: StationTuner
    let pip: PictureInPicture
    let nowPlaying: any NowPlayingCenter
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(Browser.self) private var browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showControls = true
    @State private var controlsGone = false
    @State private var lastActivity = Date()
    @State private var muted = false
    @AppStorage(Volume.key) private var volume = Volume.initial
    @FocusState private var focused: Bool

    var body: some View {
        let station = tuner.station
        ZStack {
            Color.black
            // Kept while off the air, so picture in picture survives the gap between programs.
            VideoSurface(pip: pip, close: leave)
            if tuner.offAir {
                Theme.ground
                VStack(spacing: 18) {
                    if station.imageUrl != nil {
                        StationIdentity(
                            id: station.id, name: station.name, aspect: 1, radius: 12, imageUrl: station.imageUrl
                        )
                        .frame(width: 220)
                    } else {
                        StationGlyph(size: 76)
                    }
                    Text(station.name).font(.system(size: 44, weight: .bold))
                    Text(StationText.waiting(station.onAir)).font(.system(size: 18))
                        .foregroundStyle(Theme.synopsis)
                }
            }
            if output.clock.external { AirPlayNotice(name: nil) }
            PlayerBeat(clock: output.clock, following: !browser.pictureInPicture && browser.visible) {
                let seconds = output.player.currentTime().seconds
                if let cue = model.cue(at: seconds.isFinite ? seconds : 0) {
                    CaptionText(cue, size: 22)
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, showControls ? 120 : 40)
                }
            }
            if !controlsGone || tuner.offAir { controls.opacity(showControls || tuner.offAir ? 1 : 0) }
            if let error = model.error {
                VStack(spacing: 12) {
                    Text(error).font(.system(size: 15, weight: .semibold))
                    Button("Back", action: leave).buttonStyle(SecondaryButtonStyle())
                }
                .padding(24).background(Theme.card, in: .rect(cornerRadius: 14))
            }
        }
        .foregroundStyle(Theme.light)
        .ignoresSafeArea()
        .onContinuousHover { _ in poke() }
        // Set aside, the player leaves the keys to the window it was over.
        .focusable(!browser.pictureInPicture)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(action: key)
        .onAppear { focused = true }
        .onChange(of: browser.pictureInPicture) { focused = !browser.pictureInPicture }
        .task {
            let transport = VideoTransport(back: app.skipBack, forward: app.skipForward)
            await nowPlaying.showStation({ transport.station(tuner.station, at: .now) }, stop: leave)
        }
        .task(id: lastActivity) {
            guard await ControlsFade.idle(output.player, for: ControlsFade.delay) else { return }
            if !reduceMotion { withAnimation(ControlsFade.animation) { showControls = false } }
            try? await Task.sleep(for: .seconds(ControlsFade.fade))
            if !Task.isCancelled { (showControls, controlsGone) = (false, true) }
        }
    }

    private var controls: some View {
        VStack {
            header
            Spacer()
            if !tuner.offAir { footer }
        }
        .background(
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.65), .init(color: .black.opacity(0.75), location: 1),
                ], startPoint: .top, endPoint: .bottom)
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            PlayerButton(icon: .chevronLeft, label: "Back", action: leave)
            VStack(alignment: .leading, spacing: 2) {
                Text(tuner.station.name).font(.system(size: 18, weight: .bold))
                if !tuner.offAir, let line = StationText.lines(tuner.station.onAir, kind: tuner.station.kind).first {
                    Text(line).font(.system(size: 13))
                        .foregroundStyle(Theme.synopsis)
                }
            }
            Spacer()
            if pip.controller != nil {
                PlayerButton(icon: .pictureInPicture2, label: "Picture in picture") { pip.start() }
            }
            RoutePicker(player: output.player).frame(width: 44, height: 44).accessibilityLabel("AirPlay")
        }
        // Clears the title bar's window buttons, which stay over the video.
        .padding(EdgeInsets(top: 40, leading: 20, bottom: 0, trailing: 20))
    }

    private var footer: some View {
        VStack(spacing: 10) {
            // The program's progress follows the station's clock, which runs on while playback is paused.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let progress = tuner.station.onAir.now.map { StationText.progress($0, at: context.date) }
                HStack(spacing: 12) {
                    Text(Format.clock(seconds: progress?.elapsed ?? 0)).monospacedDigit()
                    ProgressBar(value: progress?.fraction ?? 0, height: 4)
                        .accessibilityLabel("\(Int((progress?.fraction ?? 0) * 100)) percent played")
                    Text("-" + Format.clock(seconds: progress?.remaining ?? 0)).monospacedDigit()
                }
                .font(.system(size: 13))
            }
            ZStack {
                HStack(spacing: 6) {
                    PlayerButton(icon: muted ? .volumeX : .volume2, label: "Mute") {
                        muted.toggle()
                        output.player.isMuted = muted
                    }
                    PlayerVolume(player: output.player).equatable()
                    Spacer()
                    if !model.live { SubtitlesMenu(model: model, offersTracks: true) }
                    PlayerButton(icon: .maximize, label: "Full screen") {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }
                }
                QualityMenu(model: model)
            }
            .frame(minHeight: 44)
        }
        .padding(EdgeInsets(top: 0, leading: 20, bottom: 16, trailing: 20))
    }

    /// A moving pointer pokes at the display's rate, so the fade restarts at most twice a second: the controls
    /// fade 1.5 to 2 seconds after the last poke, and the surface rebuilds only on a change.
    private func poke() {
        if !showControls || controlsGone { (showControls, controlsGone) = (true, false) }
        if lastActivity.timeIntervalSinceNow < -0.5 { lastActivity = Date() }
    }

    /// Leaving ends the session and stops asking the station.
    private func leave() {
        Task { await model.stop() }
        close()
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        poke()
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.key {
        case .upArrow: volume = min(1, volume + 0.1)
        case .downArrow: volume = max(0, volume - 0.1)
        case .escape:
            if NSApp.keyWindow?.styleMask.contains(.fullScreen) == true {
                NSApp.keyWindow?.toggleFullScreen(nil)
            } else {
                leave()
            }
        default:
            switch press.characters.lowercased() {
            case "m":
                muted.toggle()
                output.player.isMuted = muted
            case "f": NSApp.keyWindow?.toggleFullScreen(nil)
            case "c" where !model.live: Task { await model.nextSubtitles() }
            default: return .ignored
            }
        }
        return .handled
    }
}
