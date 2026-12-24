import RabbitEarsKit
import SwiftUI

extension WatchDot {
    init(step: WatchStep) { self.init(step: step, glyph: 10, side: 10, outline: 2, inset: 8) }
}

/// A detail screen's watched toggle, beside the star; watched, it unwatches.
struct WatchedButton: View {
    let step: WatchStep
    let action: () -> Void

    var body: some View {
        Button(action: action) { WatchToggleFace(step: step, size: 13) }
            .buttonStyle(SecondaryButtonStyle()).fixedSize()
            .help(step.buttonLabel)
            .accessibilityLabel(step.buttonLabel)
    }
}
