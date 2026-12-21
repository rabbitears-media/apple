/// The songs whose sessions the music is opening. The server keeps one stream a device, so a video or station that
/// pauses the music and opens its own session only after `settled()` is not ended by a song's opening after it.
@MainActor
final class SongOpenings {
    private var opening = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run(_ body: () async -> Void) async {
        opening += 1
        await body()
        opening -= 1
        guard opening == 0 else { return }
        let settled = waiting
        waiting = []
        for wait in settled { wait.resume() }
    }

    func settled() async {
        while opening > 0 { await withCheckedContinuation { waiting.append($0) } }
    }
}
