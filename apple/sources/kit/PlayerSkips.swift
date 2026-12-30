import GRDB
import Observation
import RabbitEarsAPI

/// Skip Intro and Skip Credits in one playback: the segment whose control shows, and the file's
/// segments with what this playback has skipped of them. A station has none. Only `shown` is
/// observed, so the playhead's checks re-render nothing until it changes.
@MainActor
@Observable
public final class PlayerSkipping {
    /// Skip Intro or Skip Credits, while the playhead is in that segment.
    public internal(set) var shown: MediaSegment?
    @ObservationIgnored var skips = SegmentSkips([], intro: nil, credits: nil)
    /// The file `skips` holds the segments of.
    @ObservationIgnored var file: UID?
    /// The file's length, for the moments its output knows none: a Cast receiver reads none until it reports
    /// status.
    @ObservationIgnored var durationMs: Int64?
    @ObservationIgnored var watch: Task<Void, Never>?
    /// The stream loaded starts past 0, where its output has yet to report a position: a Cast
    /// receiver reads 0 until it has moved to where it was handed playback.
    @ObservationIgnored var awaitsStart = false
}

extension PlayerModel {
    /// A seek of the viewer's, through `together` when given: a segment it lands in shows its Skip
    /// control, and auto leaves it.
    public func seek(toMs ms: Int64, together: WatchTogetherModel?) {
        seeked(toMs: ms)
        output.seek(toMs: ms, together: together)
    }

    /// Marks a seek of the viewer's that the caller makes itself, as one it awaits through Watch together.
    public func seeked(toMs ms: Int64) { skipping.skips.seeked(toMs: max(0, ms)) }

    /// Skips the segment whose control shows: a seek past it, which every member of `together` follows.
    public func skipSegment(together: WatchTogetherModel?) {
        guard let segment = skipping.shown else { return }
        skipping.shown = nil
        output.seek(
            toMs: segment.skipTarget(durationMs: segmentDurationMs, together: together != nil), together: together)
    }

    /// Watches the playhead against the segments of `summary`, the file loaded to start at `startMs`, on each
    /// beat of the output's clock: as time passes and on a seek, never while paused. A new file's are read
    /// with the profile's modes as the replica holds them; the same file loaded again, as after a change of
    /// quality, keeps what this playback has skipped. A file with none, and a station, watches nothing.
    func startSegments(_ summary: MediaSummary?, from startMs: Int64) async {
        skipping.awaitsStart = startMs > 0
        if let summary, summary.id != skipping.file {
            let modes = try? await replica?.read { [profileId] in try SegmentSkips.modes(profileId, $0) }
            skipping.skips = SegmentSkips(summary.segments, intro: modes?.intro, credits: modes?.credits)
            skipping.file = summary.id
        }
        skipping.durationMs = summary?.durationMs
        skipping.watch?.cancel()
        skipping.watch = nil
        guard !skipping.skips.segments.isEmpty else { return }
        let beats = Observations { [weak self] in self?.output.clock.beat }
        skipping.watch = Task { [weak self] in
            for await _ in beats {
                guard let self, !Task.isCancelled else { return }
                checkSegment()
                if stopped { return }
            }
        }
    }

    /// The output's own length once it reports one, else the file's.
    private var segmentDurationMs: Int64? { output.durationMs ?? skipping.durationMs }

    /// Shows the segment at the playhead's Skip control, or skips it. Nothing is in play until the
    /// output has reached ready, before which it reads 0 instead of where it starts.
    func checkSegment() {
        guard !stopped, stream != nil, output.hasStarted else {
            if skipping.shown != nil { skipping.shown = nil }
            return
        }
        if skipping.awaitsStart, output.positionMs == 0 { return }
        skipping.awaitsStart = false
        let duration = segmentDurationMs
        let (show, skip) = skipping.skips.at(
            output.positionMs, durationMs: duration, together: together?.inSync == true)
        if skipping.shown != show { skipping.shown = show }
        if let skip { output.seek(toMs: skip.skipTarget(durationMs: duration, together: false)) }
    }
}

extension SegmentSkips {
    /// A profile's introSkip and creditsSkip as the replica holds them, nil where it holds none.
    static func modes(_ profile: UID, _ db: Database) throws -> (intro: SkipMode?, credits: SkipMode?) {
        let row = try Row.fetchOne(
            db, sql: "SELECT intro_skip, credits_skip FROM account WHERE id = ?", arguments: [profile])
        func mode(_ column: String) -> SkipMode? { (row?[column] as String?).map(SkipMode.init(serverValue:)) }
        return (mode("intro_skip"), mode("credits_skip"))
    }
}
