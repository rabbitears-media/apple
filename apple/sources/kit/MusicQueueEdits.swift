import Foundation

extension MusicPlayer {
    public func setShuffle(_ on: Bool) {
        queue.setShuffle(on, order: shuffleOrder)
        publish()
    }

    public func setRepeat(_ mode: RepeatMode) {
        queue.repeatMode = mode
        publish()
    }

    public func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.moveUpNext(fromOffsets: source, toOffset: destination)
    }

    public func removeFromUpNext(_ id: AudioQueue.Entry.ID) { queue.remove(id) }
    public func clearUpNext() { queue.clearUpNext() }
}
