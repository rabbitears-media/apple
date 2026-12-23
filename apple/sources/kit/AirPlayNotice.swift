import SwiftUI

/// What the player shows in the picture's place while it plays on an AirPlay receiver.
public struct AirPlayNotice: View {
    let name: String?
    let icon: LucideIcon

    /// `name` is the receiver's, where the platform tells it.
    public init(name: String?, icon: LucideIcon = .airplay) { (self.name, self.icon) = (name, icon) }

    static func text(_ name: String?) -> String { "Playing on \(name ?? "AirPlay")" }

    public var body: some View {
        VStack(spacing: 12) {
            LucideGlyph(icon, size: 56)
            Text(Self.text(name)).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.7))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
