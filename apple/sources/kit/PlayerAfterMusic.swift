extension PlayerModel {
    /// Starts once `music` has paused. The server keeps one stream a device, so a song's session still opening would
    /// otherwise end this player's.
    public func start(_ request: PlayRequest, after music: MusicPlayer?) async {
        await music?.pause()
        await start(request)
    }

    /// Tunes in once `music` has paused, as `start(_:after:)` starts; on `output` its stream's end is the program's.
    public func tune(_ tuner: StationTuner, on output: AVPlayerOutput? = nil, after music: MusicPlayer?) async {
        await music?.pause()
        if let output { await tune(tuner, on: output) } else { await tune(tuner) }
    }
}
