import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// The active profile's Settings, pushed onto the tab's stack: a page for each section, every
/// setting saved as it is changed. This iPhone's settings are this iPhone's alone. On a wide iPad
/// the sections' pages open beside the list instead.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.shellLayout) private var layout
    @State private var friends: FriendsModel?
    @State private var chosen = PreferencesSection.browsing
    @State private var pushed: PreferencesSection?

    var body: some View {
        Group {
            if layout.wide, let profile = model.activeProfile {
                HStack(spacing: 0) {
                    list.frame(width: 384)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    page(chosen, profile).id(chosen).frame(maxWidth: .infinity)
                }
            } else {
                list
            }
        }
        .preferencesPage("Settings")
        .navigationDestination(item: $pushed) { section in
            if let profile = model.activeProfile { page(section, profile) }
        }
        // A household live event, as a request received or accepted elsewhere, reads them again.
        .task(id: model.live.household) {
            let next = friends ?? FriendsModel(app: model)
            await next.load()
            friends = next
        }
    }

    private var list: some View {
        List {
            if let profile = model.activeProfile {
                let sections = PreferencesLayout.sections(
                    kid: profile.kind != .adult, downloads: model.downloads != nil,
                    household: model.householdPage != nil,
                    friends: friends?.offered == true)
                ForEach(sections, id: \.self) { group in
                    Section {
                        ForEach(group, id: \.self) { section in link(section) }
                    }
                    .preferencesRows()
                }
            }
        }
    }

    @ViewBuilder
    private func link(_ section: PreferencesSection) -> some View {
        let selected = layout.wide && chosen == section
        let link = Button {
            if layout.wide { chosen = section } else { pushed = section }
        } label: {
            SettingRow(title: section.title, icon: section.icon, tint: section.tint, trailingIcon: .chevronRight) {
                trailing(section)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Theme.amber : Theme.primary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        if section == .friends { link.needsServer(.friends) } else { link }
    }

    @ViewBuilder
    private func trailing(_ section: PreferencesSection) -> some View {
        if let friends, section == .friends || section == .household {
            let received = section == .friends ? friends.waiting : friends.householdOffers.count
            if received > 0 {
                Text("\(received)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.red, in: .capsule)
                    .accessibilityLabel("\(received) waiting")
            }
            if section == .friends {
                Text("\(friends.friends.count)").font(.system(size: 15)).foregroundStyle(Theme.secondary)
            }
        } else if section == .whatsNew {
            Text(Changelog.version).font(.system(size: 15)).foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder
    private func page(_ section: PreferencesSection, _ profile: Account) -> some View {
        switch section {
        case .browsing: BrowsingPreferences()
        case .playback: PlaybackPreferences()
        case .downloads: model.downloads.map { DownloadsPreferences(store: $0, profile: profile) }
        case .device: DevicePreferences()
        case .household: HouseholdPreferences(friends: friends)
        case .friends: friends.map { FriendsScreen(model: $0) }
        case .account: AccountPreferences()
        case .credits: CreditsPage(app: model)
        case .whatsNew: WhatsNewPage()
        case .troubleshooting: TroubleshootingPage()
        }
    }
}

extension View {
    /// A Settings page's list on the app's ground, its title inline.
    func preferencesPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.amber)
            .foregroundStyle(Theme.primary)
    }

    /// A Settings group's rows on the raised card color.
    func preferencesRows() -> some View { listRowBackground(Theme.raised) }
}

/// Hide kids' content for an adult, and the profile's Home rows, each with its switch,
/// dragged into order; Continue watching is always first, so it is not among them.
struct BrowsingPreferences: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?

    var body: some View {
        List {
            if let profile = model.activeProfile {
                if profile.kind == .adult {
                    Section {
                        Toggle(
                            isOn: Binding(
                                get: { profile.hideKidsContent == true },
                                set: { on in
                                    saving {
                                        try await model.savePreferences(for: profile, color: nil, hideKidsContent: on)
                                    }
                                })
                        ) {
                            SettingText(
                                title: "Hide kids\u{2019} content",
                                detail: "Movies, shows and YouTube channels for kids stay out of your browsing.")
                        }
                    }
                    .preferencesRows()
                }
                Section {
                    ForEach(profile.homeRowSettings, id: \.kind) { row in
                        Toggle(
                            isOn: Binding(
                                get: { row.enabled },
                                set: { on in
                                    saveRows {
                                        $0 = $0.map { $0.kind == row.kind ? .init(kind: $0.kind, enabled: on) : $0 }
                                    }
                                })
                        ) {
                            Text(row.kind.label).font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .onMove { from, to in saveRows { $0.move(fromOffsets: from, toOffset: to) } }
                } header: {
                    Text("Home rows")
                } footer: {
                    Text("Drag to reorder. Continue watching is always first.")
                }
                .preferencesRows()
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).preferencesRows() }
            }
        }
        // Reorder handles on the Home rows; the rows without `onMove` take none.
        .environment(\.editMode, .constant(.active))
        .preferencesPage("Browsing")
    }

    private func saveRows(_ change: @escaping (inout [HomeRowSetting]) -> Void) {
        guard let profile = model.activeProfile else { return }
        saving { try await model.saveHomeRows(of: profile, change) }
    }

    private func saving(_ save: @escaping () async throws -> Void) {
        Task {
            do {
                try await save()
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}

/// Remember profile, and Skip PIN while it is on: this iPhone's alone. Then Link a TV.
struct DevicePreferences: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle(isOn: $model.profileMemory.remember) {
                    SettingText(
                        title: "Remember profile",
                        detail: "Open as the last profile used on this \(UIDevice.current.model), "
                            + "without Who\u{2019}s watching.")
                }
                if model.profileMemory.remember {
                    Toggle(isOn: $model.profileMemory.skipPin) {
                        SettingText(
                            title: "Skip PIN",
                            detail: "Don\u{2019}t ask for that profile\u{2019}s PIN when Rabbit Ears opens.")
                    }
                }
            }
            .preferencesRows()
            Section {
                NavigationLink {
                    LinkTVPage()
                } label: {
                    SettingText(title: "Link a TV", detail: "Sign in a TV with the code it shows.")
                }
            }
            .preferencesRows()
        }
        .preferencesPage(PreferencesSection.device.title)
    }
}

/// The avatar card, then, for an adult, what they manage of their own account; leaving and
/// deleting confirm first.
struct AccountPreferences: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var leaving = false
    @State private var deleting = false

    var body: some View {
        List {
            if let profile = model.activeProfile, let avatar = model.avatarSettings {
                avatarCard(profile, avatar)
                if profile.kind == .adult {
                    let admin = profile.isAdmin ? model.endpoint?.resolve("/admin/") : nil
                    let rows = PreferencesLayout.account(
                        ownPin: model.setsOwnPin, admin: admin != nil, visiting: model.visiting)
                    ForEach(rows, id: \.self) { group in
                        Section {
                            ForEach(group, id: \.self) { row in
                                self.row(row, profile, admin: admin)
                            }
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .preferencesRows()
                    }
                }
                if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.red).preferencesRows() }
            }
        }
        .preferencesPage(PreferencesSection.account.title)
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .confirmationDialog("Leave this household?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { saving { try await model.leaveHousehold() } }
        } message: {
            Text("You stay in your own household, and nothing of yours is deleted.")
        }
    }

    private func avatarCard(_ profile: Account, _ avatar: AvatarSettings) -> some View {
        Section {
            HStack(spacing: 14) {
                Avatar(account: profile, size: 56)
                Text(profile.name).font(.system(size: 18, weight: .bold))
            }
            .frame(minHeight: 56)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if avatar.offersGravatar {
                Toggle(
                    isOn: Binding(
                        get: { avatar.usesGravatar }, set: { on in saving { try await model.setUseGravatar(on) } })
                ) {
                    Text("Use Gravatar").font(.system(size: 15, weight: .semibold))
                }
            }
            if avatar.showsColors {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Monogram color").font(.system(size: 15, weight: .semibold))
                    ColorSwatches(selected: profile.color) { hex in saving { try await model.setMonogramColor(hex) } }
                }
                .padding(.vertical, 4)
            }
        }
        .preferencesRows()
    }

    @ViewBuilder
    private func row(_ row: AccountRow, _ profile: Account, admin: URL?) -> some View {
        switch row {
        case .password: NavigationLink(row.title) { ChangePasswordView() }.frame(minHeight: 44)
        case .pin: NavigationLink(row.title) { PinPage(member: profile) }.frame(minHeight: 44)
        case .admin:
            Button {
                if let admin { openURL(admin) }
            } label: {
                HStack {
                    Text(row.title)
                    Spacer()
                    LucideGlyph(.externalLink, size: 17).foregroundStyle(Theme.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(Theme.primary)
        case .leave:
            Button(row.title, role: .destructive) { leaving = true }.frame(minHeight: 44)
                .foregroundStyle(Theme.red)
        case .delete:
            Button(row.title, role: .destructive) { deleting = true }.frame(minHeight: 44)
                .foregroundStyle(Theme.red)
        }
    }

    private func saving(_ save: @escaping () async throws -> Void) {
        Task {
            do {
                try await save()
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}
