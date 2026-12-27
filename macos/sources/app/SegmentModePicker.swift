import RabbitEarsKit
import SwiftUI

/// Playback's Intros or Credits: what the player does in that segment of a title, listed only while the server
/// finds them.
struct SegmentModePicker: View {
    @Environment(AppModel.self) private var model
    let kind: MediaSegment.KindPayload
    let mode: SkipMode
    let set: (SkipMode) -> Void

    var body: some View {
        let title = kind == .intro ? "Intros" : "Credits"
        if model.offersSkipSegments {
            SettingRow(
                title: title,
                detail: kind == .intro
                    ? "What the player does in a title’s intro, once the server has found it."
                    : "What the player does in the credits; skipping credits that run to the end goes on to "
                        + "what’s up next."
            ) {
                Picker(title, selection: Binding(get: { mode }, set: set)) {
                    ForEach(SkipMode.allCases, id: \.self) { Text($0.label(for: kind)).tag($0) }
                }
            }
        }
    }
}
