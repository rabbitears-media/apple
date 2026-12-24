import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

extension WatchDot {
    init(step: WatchStep) { self.init(step: step, glyph: 22, side: 22, outline: 3, inset: 14) }
}

/// A details screen's watched toggle, beside the star; watched, it unwatches.
struct WatchedButton: View {
    let step: WatchStep
    let action: () -> Void

    var body: some View {
        Button(action: action) { WatchToggleFace(step: step, size: 30, yieldsToFocus: true) }
            .buttonStyle(TVButtonStyle())
    }
}

/// The watched toggle of a title, show or season; a container marks every episode under it.
struct ItemWatchedButton: View {
    @Environment(CatalogModel.self) private var model
    let item: Item

    var body: some View {
        let step = model.catalog.watchStep(item.id)
        WatchedButton(step: step) { Task { await model.setWatched(step.toggled, for: item) } }
    }
}
