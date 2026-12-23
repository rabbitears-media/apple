import RabbitEarsKit
import SwiftUI

/// As the Settings app lays out its pages: what the page is on the left, its title and rows on the right.
struct SettingsPage<Side: View, Rows: View>: View {
    let title: String
    @ViewBuilder var side: Side
    @ViewBuilder var rows: Rows

    var body: some View {
        HStack(alignment: .top, spacing: 90) {
            VStack(spacing: 28) { side }
                .multilineTextAlignment(.center)
                .frame(width: 620)
                .padding(.top, 60)
            VStack(alignment: .leading, spacing: 34) {
                Text(title).font(.system(size: 52, weight: .bold))
                VStack(alignment: .leading, spacing: 24) { rows }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .focusSection()
            }
            .frame(maxWidth: 1000, maxHeight: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
        }
        .padding(Theme.safeArea)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension SettingsPage where Side == ProfileSide {
    init(title: String, @ViewBuilder rows: () -> Rows) {
        self.init(title: title, side: { ProfileSide() }, rows: rows)
    }
}

extension SettingsPage where Side == IconSide {
    init(title: String, icon: LucideIcon, @ViewBuilder rows: () -> Rows) {
        self.init(title: title, side: { IconSide(icon: icon) }, rows: rows)
    }
}

/// A page's own glyph in place of the profile, for a page that is not the profile's.
struct IconSide: View {
    let icon: LucideIcon

    var body: some View { LucideGlyph(icon, size: 200).foregroundStyle(Theme.synopsis) }
}

/// The active profile's avatar, large, over their name.
struct ProfileSide: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let profile = model.activeProfile {
            Avatar(account: profile, size: 280)
            Text(profile.name).font(.system(size: 44, weight: .semibold))
        }
    }
}

/// Rows in one rounded card, a hairline between each.
struct SettingsCard<Rows: View>: View {
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: rows) { rows in
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.leading, 30) }
                    rows[index]
                }
            }
        }
        .background(Theme.raised, in: .rect(cornerRadius: 22))
    }
}

/// A row of a `SettingsCard`: its content at the card's insets.
struct SettingsRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 22) { content }
            .font(.system(size: 30, weight: .medium))
            .padding(.horizontal, 30)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
    }
}
