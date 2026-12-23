import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// A setting's name with a line on what it does.
struct SettingText: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
        }
    }
}

/// A Settings row: its title and a line on it beside an optional glyph, then what trails: a count,
/// a value, and a chevron or external-link glyph.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var icon: LucideIcon?
    var tint = Theme.primary
    var trailingIcon: LucideIcon?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                LucideGlyph(icon, size: 22).foregroundStyle(tint).accessibilityHidden(true)
            }
            SettingText(title: title, detail: detail)
            Spacer()
            trailing
            if let trailingIcon {
                LucideGlyph(trailingIcon, size: 16).foregroundStyle(Theme.secondary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

extension SettingRow where Trailing == EmptyView {
    init(
        title: String, detail: String? = nil, icon: LucideIcon? = nil, tint: Color = Theme.primary,
        trailingIcon: LucideIcon? = nil
    ) {
        self.init(title: title, detail: detail, icon: icon, tint: tint, trailingIcon: trailingIcon) { EmptyView() }
    }
}

/// The server's profile colors to pick one from.
struct ColorSwatches: View {
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(ProfilePalette.colors.enumerated()), id: \.element) { index, hex in
                let chosen = selected?.uppercased() == hex
                Button {
                    pick(hex)
                } label: {
                    Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 32, height: 32)
                        .overlay(Circle().stroke(.white, lineWidth: chosen ? 3 : 0))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(index + 1)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}
