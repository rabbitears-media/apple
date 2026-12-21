import RabbitEarsKit
import SwiftUI

/// The top-level sections' data, made once per profile and kept with the
/// sections themselves, which stay built while the shell shows: moving along
/// the bar shows a section as it was, and nothing is read again for it.
@MainActor
@Observable
final class Sections {
    let home = HomeModel()
    let music: MusicBoard
    let youTube: YouTubeBoard
    @ObservationIgnored let grids = GridLists()
    /// The sections built so far: each as it is first shown, and every one once the launch has handed off.
    var built: Set<ShellTab> = []
    /// The listing each board last read, so a section appearing again, as a
    /// page pushed over the shell closes, reads it again only once it changes.
    @ObservationIgnored var listed: [ShellTab: String] = [:]
    /// The changes each board had heard of when it last read (`fresh`).
    @ObservationIgnored var heard: [ShellTab: String] = [:]

    init(music: MusicBoard, youTube: YouTubeBoard) {
        (self.music, self.youTube) = (music, youTube)
    }

    /// Whether `tab`'s board, read once, should read again for `cause`: the
    /// players' closings and the library and favorites changes heard since.
    /// A hidden section waits until it is shown.
    func fresh(_ tab: ShellTab, shown: Bool, cause: String) -> Bool {
        guard shown, let last = heard[tab], last != cause else { return false }
        heard[tab] = cause
        return true
    }
}

extension EnvironmentValues {
    /// Whether the top-level section around a view is the one in view; true off the shell.
    @Entry var sectionShown = true
}
