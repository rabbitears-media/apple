import RabbitEarsAPI

public typealias MediaSegment = Components.Schemas.MediaSegment
public typealias SkipMode = Components.Schemas.SkipMode

/// Skip Intro and Skip Credits: what a player does while the playhead is in a file's segment, by the
/// profile's introSkip and creditsSkip, as MediaSegment's description has every player do it.
extension MediaSegment {
    /// Credits ending this near the file's end end playback when skipped, so Up next follows.
    static let creditsEndMs: Int64 = 5000
    /// How far short of the file's end such a skip lands in a Watch together: a seek to the very end
    /// ends this player before the others hear of it, where this way each reaches its end itself.
    static let togetherEndMs: Int64 = 1000

    /// Its Skip control's name; nil for a kind this build does not know, which shows none.
    public var skipLabel: String? { kind.skipLabel }

    /// Where skipping it seeks: its end, or the file's end for credits that end within `creditsEndMs` of it.
    public func skipTarget(durationMs: Int64?, together: Bool) -> Int64 {
        guard kind == .credits, let durationMs, durationMs - endMs <= Self.creditsEndMs else { return endMs }
        return durationMs - (together ? Self.togetherEndMs : 0)
    }
}

extension Account {
    /// What the player does in a file's intro and credits; the button until the profile chooses.
    public var introSkipMode: SkipMode { introSkip ?? .button }
    public var creditsSkipMode: SkipMode { creditsSkip ?? .button }
}

extension MediaSegment.KindPayload {
    var skipLabel: String? {
        switch self {
        case .intro: "Skip Intro"
        case .credits: "Skip Credits"
        case .unknown: nil
        }
    }
}

extension SkipMode {
    /// As Settings lists it for a kind: "Show Skip Intro", "Skip automatically" or "Off".
    public func label(for kind: MediaSegment.KindPayload) -> String {
        switch self {
        case .auto: "Skip automatically"
        case .off: "Off"
        case .button, .unknown: "Show " + (kind.skipLabel ?? "Skip")
        }
    }
}

/// One playback's segments. Auto skips each at most once, when play starts in it or reaches it; one
/// the viewer seeks into is theirs, and shows its Skip control instead, as one does in a Watch together,
/// where one member's auto must not move everyone unasked.
public struct SegmentSkips: Sendable {
    let segments: [MediaSegment]
    let intro: SkipMode
    let credits: SkipMode
    private var done: Set<UID> = []

    /// A nil mode is a profile that never chose, which gets the button.
    public init(_ segments: [MediaSegment], intro: SkipMode?, credits: SkipMode?) {
        self.segments = segments
        self.intro = intro ?? .button
        self.credits = credits ?? .button
    }

    /// The viewer moved the playhead to ms.
    public mutating func seeked(toMs ms: Int64) {
        if let segment = segment(at: ms, durationMs: nil) { done.insert(segment.id) }
    }

    /// At ms as it plays: the segment whose Skip control shows, or the one to skip now.
    public mutating func at(
        _ ms: Int64, durationMs: Int64?, together: Bool
    ) -> (show: MediaSegment?, skip: MediaSegment?) {
        guard let segment = segment(at: ms, durationMs: durationMs), segment.skipLabel != nil else { return (nil, nil) }
        switch segment.kind == .intro ? intro : credits {
        case .off: return (nil, nil)
        case .auto where !done.contains(segment.id):
            done.insert(segment.id)
            return together ? (segment, nil) : (nil, segment)
        default: return (segment, nil)
        }
    }

    /// At or past its start and before its end, or the file's when that comes first.
    private func segment(at ms: Int64, durationMs: Int64?) -> MediaSegment? {
        segments.first { ms >= $0.startMs && ms < min($0.endMs, durationMs ?? .max) }
    }
}

extension AppModel {
    /// Settings shows Intros and Credits only while the server's skipSegments setting is on.
    public var offersSkipSegments: Bool { me?.skipSegments == true }
}
