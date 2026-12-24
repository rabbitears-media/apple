import SwiftUI

/// A tile's or row's corner mark in amber: a disc while unwatched, a ring holding what is left once
/// started, none once watched. The icon is drawn `glyph` points square in a `side` frame.
public struct WatchDot: View {
    let step: WatchStep
    let glyph: CGFloat
    let side: CGFloat
    let outline: CGFloat
    let inset: CGFloat

    public init(step: WatchStep, glyph: CGFloat, side: CGFloat, outline: CGFloat, inset: CGFloat) {
        (self.step, self.glyph, self.side, self.outline, self.inset) = (step, glyph, side, outline, inset)
    }

    public var body: some View {
        if let icon = step.dotIcon, let label = step.dotLabel {
            LucideGlyph(icon, size: glyph)
                .foregroundStyle(Color(hex: Palette.amber)).frame(width: side, height: side)
                .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: outline)).padding(inset)
                .accessibilityLabel(label)
        }
    }
}

/// The face of a detail screen's watched toggle, beside the star: amber until watched, when the ring takes
/// the color around it as an unset star does. With `yieldsToFocus`, a focused button's own color shows
/// instead of amber, so it reads on the light fill a focus lift draws.
public struct WatchToggleFace: View {
    @Environment(\.isFocused) private var focused
    let step: WatchStep
    let size: CGFloat
    let yieldsToFocus: Bool

    public init(step: WatchStep, size: CGFloat, yieldsToFocus: Bool = false) {
        (self.step, self.size, self.yieldsToFocus) = (step, size, yieldsToFocus)
    }

    public var body: some View {
        let glyph = LucideGlyph(step.icon, size: size).accessibilityLabel(step.buttonLabel)
        if step.tinted && !(yieldsToFocus && focused) {
            glyph.foregroundStyle(Color(hex: Palette.amber))
        } else {
            glyph
        }
    }
}
