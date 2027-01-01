import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Follows the server's live events while the window is in view, loads again
/// what each says has changed, and shows the app's brief notices.
struct LiveUpdates: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    let catalog: CatalogModel?
    let stations: StationsModel?
    let playlists: PlaylistsModel?
    /// The window can be seen (`Browser.visible`).
    let visible: Bool

    func body(content: Content) -> some View {
        let inView = scenePhase != .background && visible
        content
            .task(id: "\(catalog.map { ObjectIdentifier($0).hashValue } ?? 0)/\(inView)") {
                await model.followLive(catalog, inView: inView)
            }
            .task(id: "\(model.activeProfile?.id.description ?? "")/\(inView)") {
                await model.followWatchTogethers(inView: inView)
            }
            // Requests goes on and off by a household event, which a replica change does not carry.
            .task(id: "\(model.activeProfile?.id.description ?? "")/\(inView)") {
                await model.followHousehold(inView: inView)
            }
            // A playlist's tile and page show how much of it is watched.
            .rereadingOnWatch { await playlists?.load() }
            // Each screen follows the changes of what it shows; these hold behind a player and catch up once.
            .loading(on: model.live.stations, initial: false) {
                if model.activeProfile?.kind == .adult { Task { await stations?.loadMine() } }
            }
            .loading(on: model.live.playlists, initial: false) { Task { await playlists?.load() } }
            .overlay(alignment: .bottom) {
                if let notice = model.live.notice {
                    Text(notice).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14)
                        .frame(height: 32).background(.black.opacity(0.8), in: .capsule).padding(.bottom, 28)
                }
            }
    }
}
