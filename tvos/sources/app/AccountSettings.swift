import RabbitEarsKit
import SwiftUI

/// Account's heading, which takes no focus: the profile's avatar beside its name.
struct AccountHeading: View {
    let profile: Account

    var body: some View {
        HStack(spacing: 20) {
            Avatar(account: profile, size: 64)
            Text(profile.name).font(.system(size: 32, weight: .bold))
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Monogram color's choices: a disc of each palette color in rows of `SettingsLevels.columns`, the current
/// one ticked. Under focus, the disc at `cursor` lifts in a ring; the grid is one control, which the
/// remote's directions move across.
struct ColorDiscs: View {
    @Environment(\.isFocused) private var focused
    let choices: [TVChoice]
    let cursor: Int

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(72), spacing: 34), count: SettingsLevels.columns)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 34) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                let lifted = focused && index == cursor
                Circle().fill(Color(hex: choice.color)).frame(width: 72, height: 72)
                    .overlay { if choice.checked { LucideGlyph(.check, size: 34).foregroundStyle(.white) } }
                    .overlay { if lifted { Circle().strokeBorder(Theme.light, lineWidth: 4).padding(-10) } }
                    .scaleEffect(lifted ? 1.14 : 1)
                    .shadow(color: .black.opacity(lifted ? 0.7 : 0), radius: 20, y: 16)
                    .animation(.easeOut(duration: 0.15), value: lifted)
            }
        }
        .padding(.horizontal, 30).padding(.vertical, 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monogram color")
        .accessibilityValue(
            choices.indices.contains(cursor)
                ? choices[cursor].label + (choices[cursor].checked ? ", selected" : "") : "")
    }
}

/// The grid's own drawing stands for its focus.
struct ColorGridStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

extension TVChoice {
    /// 0xRRGGBB of a color choice; black for any other.
    var color: UInt32 {
        if case .color(let hex) = value { return ProfilePalette.rgb(hex) ?? 0 }
        return 0
    }
}
