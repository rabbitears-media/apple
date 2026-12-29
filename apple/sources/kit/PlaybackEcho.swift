import Foundation
import RabbitEarsAPI

/// A player on this device, whose own position reports come back as watch
/// changes of what it plays.
@MainActor
public protocol PlaysHere: AnyObject, Sendable {
    /// The item playing here and where it is; nil while paused, stopped, between items or on a station.
    var playingHere: (item: UID, positionMs: Int64)? { get }
}

/// Which watch changes pass while an item plays on this device. Its reports
/// come back every report interval as changes naming its watch state alone,
/// which every screen would read again for. One heard under `settledMs`
/// into the item passes, as does the first heard from there on; the rest
/// wait, and come back as one change once the item no longer plays here.
/// Every other change passes.
@MainActor
struct PlaybackEcho {
    /// A report interval past where a position is first kept. By then a report keeping one has been made, so the
    /// first change heard from here on carries it unless the sync took that long or a seek jumped past it; later
    /// ones only move it.
    static let settledMs = ActionQueue.minResumeMs + Int64(PlayerModel.reportInterval.components.seconds) * 1000
    private(set) var item: UID?
    private var settled = false
    private var held: [String: Set<Replica.Key>] = [:]

    /// `item` plays here from now, or nothing does: what was held for another comes back as one change.
    mutating func play(_ item: UID?) -> Replica.Change? {
        guard item != self.item else { return nil }
        defer { (self.item, settled, held) = (item, false, [:]) }
        return held.isEmpty ? nil : Replica.Change(group: .watched, scope: .rows(held))
    }

    /// Whether `change`, heard with the item at `positionMs`, passes now; one that does not waits for `play`.
    mutating func passes(_ change: Replica.Change, at positionMs: Int64) -> Bool {
        guard let item, change.group == .watched, case .rows(let rows) = change.scope,
            Set(rows.keys) == ["watch_state"], change.watchStates == [item], positionMs >= Self.settledMs
        else { return true }
        guard settled else {
            settled = true
            return true
        }
        held.merge(rows) { $0.union($1) }
        return false
    }
}

extension PlayerModel {
    public var playingHere: (item: UID, positionMs: Int64)? {
        guard let item, stream != nil, !output.clock.paused else { return nil }
        return (item.id, output.positionMs)
    }
}

extension MusicPlayer {
    public var playingHere: (item: UID, positionMs: Int64)? {
        guard playing, station == nil, stream != nil, let song = queue.current?.song else { return nil }
        return (song.id, positionMs)
    }
}
