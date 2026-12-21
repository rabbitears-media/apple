import RabbitEarsKit
import SwiftUI

extension View {
    /// A control that plays: the remote's Play/Pause, while it has focus, runs `action` as Select does.
    /// Without one, Play/Pause passes on to the music.
    func playsOnPlayKey(_ action: (() -> Void)?) -> some View {
        modifier(PlaysOnPlayKey(action: action))
    }
}

private struct PlaysOnPlayKey: ViewModifier {
    let action: (() -> Void)?
    @FocusState private var focused: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onPlayPauseCommand(perform: action.map { action in { PlayKey.shared.press(action) } })
            .onChange(of: focused, initial: true) { _, now in PlayKey.shared.focus(id, now ? action : nil) }
            .onDisappear { PlayKey.shared.focus(id, nil) }
    }
}
