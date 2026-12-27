import RabbitEarsKit
import SwiftUI

/// Settings' header: at the sections, the active profile's avatar beside "Settings" over their name; deeper,
/// the way there, its last crumb in the accent.
struct SettingsHeader: View {
    @Environment(AppModel.self) private var model
    let crumbs: [String]

    var body: some View {
        if crumbs.count == 1 {
            HStack(spacing: 24) {
                if let profile = model.activeProfile { Avatar(account: profile, size: 88) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(crumbs[0]).font(.system(size: 48, weight: .bold))
                    if let profile = model.activeProfile {
                        Text(profile.name).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .frame(height: 100, alignment: .leading)
        } else {
            HStack(spacing: 12) {
                ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                    let last = index == crumbs.count - 1
                    Text(crumb).font(.system(size: 30, weight: last ? .bold : .regular))
                        .foregroundStyle(last ? Theme.amber : Theme.secondary)
                    if !last { LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary) }
                }
            }
            .frame(height: 100, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A full-screen page of Settings of its own: its title over one column.
struct SettingsScreen<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 48, weight: .bold))
                if let detail { Text(detail).font(.system(size: 26)).foregroundStyle(Theme.secondary) }
            }
            .frame(height: 100, alignment: .leading)
            content.padding(.top, 40).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(Theme.safeArea)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// One raised panel of rows.
struct SettingsPanel<Rows: View>: View {
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { rows }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.raised, in: .rect(cornerRadius: 22))
    }
}

/// A row of a `SettingsPanel`: a leading glyph's slot, its label with any detail under it, then what trails.
struct SettingsRow<Leading: View, Trailing: View>: View {
    let label: String
    var detail: String?
    /// Takes the detail's place in the accent: why the row last failed to save.
    var error: String?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 22) {
            leading.frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                if let note = error ?? detail {
                    Text(note).font(.system(size: 24, weight: .regular))
                        .foregroundStyle(error == nil ? Theme.secondary : Theme.amber)
                }
            }
            .padding(.vertical, 14)
            Spacer(minLength: 0)
            trailing
        }
        .font(.system(size: 30, weight: .medium))
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(label: String, detail: String? = nil, error: String? = nil, @ViewBuilder leading: () -> Leading) {
        self.init(label: label, detail: detail, error: error, leading: leading, trailing: { EmptyView() })
    }
}

/// Dim text between a panel's rows, which takes no focus.
struct SettingsCaption: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 24)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 4)
    }
}

/// A thin rule between a panel's groups.
struct SettingsRule: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 4)
    }
}

extension TVSettings {
    /// The active profile's, this Apple TV's, and the library's languages once loaded.
    @MainActor
    init(model: AppModel, languages: TrackLanguages?) {
        self.init()
        let profile = model.activeProfile
        kid = profile.map { $0.kind != .adult } == true
        hidesKids = profile?.hideKidsContent == true
        autoplay = profile?.autoplay ?? true
        homeRows = profile?.homeRowSettings ?? []
        skipForward = profile?.skipForward ?? .standard
        skipBack = profile?.skipBack ?? .standard
        introSkip = profile?.introSkipMode ?? .button
        creditsSkip = profile?.creditsSkipMode ?? .button
        skipSegments = model.offersSkipSegments
        audioLanguage = profile?.audioLanguage
        subtitleLanguage = profile?.subtitleLanguage
        audioLanguages = languages?.audio
        subtitleLanguages = languages?.subtitle
        avatar = model.avatarSettings
        color = profile?.color
        remember = model.profileMemory
        household = model.householdPage
    }
}
