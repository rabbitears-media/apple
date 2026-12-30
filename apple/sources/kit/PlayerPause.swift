import Foundation
import Observation
import RabbitEarsAPI

extension PlayerModel {
    /// Plays after a pause, through Watch together when given. A reported pause of a minute or more is ended
    /// first, so a session the server ended meanwhile is replaced before anything plays; a shorter one plays at
    /// once, and the next tick ends it.
    public func resume(together: WatchTogetherModel? = nil) async {
        if let session = stream?.sessionId, cast == nil, let pausedSince, pausedSince.timeIntervalSinceNow <= -60 {
            await endPause(session)
        }
        guard !stopped else { return }
        if let together { await together.play() } else { output.play() }
    }

    /// Whether a tick belongs to a pause, which is reported once, when its toggle has not; the ticks then stop
    /// until the output plays. The first tick after a pause ended by something other than `resume`, such as the
    /// picture in picture window, ends it.
    func tickedWhilePaused(_ session: UID) async -> Bool {
        if output.isPaused {
            if pausedSince == nil { await reportPosition() }
            reportOnPlay()
            return true
        }
        guard pausedSince != nil else { return false }
        await endPause(session)
        return true
    }

    /// Ticks every report interval; `tickedWhilePaused` stops it for a pause.
    func report() {
        reporter?.cancel()
        reporter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: PlayerModel.reportInterval)
                guard let self, !Task.isCancelled else { return }
                await self.tick()
            }
        }
    }

    /// Stops the reporter, since a reported pause sends nothing until it ends, and starts it again once the output
    /// plays.
    func reportOnPlay() {
        reporter?.cancel()
        reporter = nil
        withObservationTracking {
            _ = output.clock.paused
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, reporter == nil, !stopped, stream != nil, cast == nil else { return }
                if output.clock.paused { reportOnPlay() } else { report() }
            }
        }
    }

    /// Tells the server a reported pause is over. Where it ended the session meanwhile, as it does after 30
    /// minutes with no report, a new one starts where it stood; a restart of a paused stream stays paused.
    private func endPause(_ session: UID) async {
        guard pausedSince != nil else { return }
        pausedSince = nil
        do {
            _ = try await client.reportPlaybackPosition(
                path: .init(sessionId: session), body: .json(.init(positionMs: output.positionMs, paused: false))
            ).noContent
        } catch  where APIError.from(error)?.status == 404 {
            if let station {
                await tune(station)
            } else {
                await start(audioTrackId: audioTrackId, editionId: editionId, positionMs: output.positionMs)
            }
        } catch {}
    }
}
