import SwiftUI

/// A player's icon button, in the 44-point circle its other buttons take.
public struct PlayerButton: View {
    #if os(macOS)
        public static let defaultSize: CGFloat = 18
    #else
        public static let defaultSize: CGFloat = 22
    #endif

    let icon: LucideIcon
    let label: String
    let size: CGFloat
    let action: () -> Void

    public init(icon: LucideIcon, label: String, size: CGFloat = Self.defaultSize, action: @escaping () -> Void) {
        (self.icon, self.label, self.size, self.action) = (icon, label, size, action)
    }

    public var body: some View {
        Button(action: action) {
            LucideGlyph(icon, size: size).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
