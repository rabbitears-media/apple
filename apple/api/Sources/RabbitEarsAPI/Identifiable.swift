// Every schema with an `id` is identified by it, so SwiftUI lists take them as is.
extension Components.Schemas.Item: Identifiable {}
extension Components.Schemas.Account: Identifiable {}
extension Components.Schemas.Track: Identifiable {}
extension Components.Schemas.Genre: Identifiable {}
extension Components.Schemas.Person: Identifiable {}
extension Components.Schemas.MusicArtist: Identifiable {}
extension Components.Schemas.MusicAlbum: Identifiable {}
extension Components.Schemas.MusicSong: Identifiable {}
extension Components.Schemas.Playlist: Identifiable {}
extension Components.Schemas.PlaylistEntry: Identifiable {}
extension Components.Schemas.Collection: Identifiable {}
extension Components.Schemas.YouTubeChannel: Identifiable {}
extension Components.Schemas.YouTubeVideo: Identifiable {}
extension Components.Schemas.WatchTogether: Identifiable {}
extension Components.Schemas.Station: Identifiable {}

extension Components.Schemas.YouTubeVideo {
    /// Stores the server's watch step. The kit declares its own `watchStep` on a video, which hides
    /// the stored field from code outside this module.
    public mutating func setWatchStep(percent: Int) {
        watchStep = WatchStepPayload(value1: percent)
    }
}
