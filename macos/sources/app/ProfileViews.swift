import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

struct ProfileMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Browser.self) private var browser

    var body: some View {
        Menu {
            Button("Switch profile") { Task { await model.switchProfile() } }
            if model.offersPreferences { Button("Settings…") { browser.openPreferences() } }
            if model.requestsOffered { Button(RequestsText.title) { browser.openRequests() }.needsServer(.requests) }
            Divider()
            Button("Sign out") { Task { await model.signOut() } }
        } label: {
            HStack(spacing: 8) {
                if let profile = model.activeProfile { Avatar(account: profile, size: 22) }
                Text(model.activeProfile?.name ?? "").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Spacer()
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Profile: \(model.activeProfile?.name ?? "")")
    }
}

/// The active profile's settings, a page of the main window: each saved as
/// it is changed, with what an adult manages of their own account, and their friends.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State var pane = PreferencesSection.browsing
    @State private var error: String?
    @State private var settingPin = false
    @State private var leaving = false
    @State private var changingPassword = false
    @State private var deleting = false
    @State private var linkingTV = false
    @State private var friends: FriendsModel?
    @State private var languages: TrackLanguages?

    var body: some View {
        HStack(spacing: 0) {
            if let profile = model.activeProfile {
                sections(profile).frame(width: 210)
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    detail(profile)
                    if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.red) }
                }
                .padding(EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageTitle("Settings")
        .sheet(isPresented: $settingPin) { if let profile = model.activeProfile { PinSheet(member: profile) } }
        .sheet(isPresented: $changingPassword) { ChangePasswordView() }
        .sheet(isPresented: $deleting) { DeleteAccountView() }
        .sheet(isPresented: $linkingTV) { LinkTVSheet() }
        .confirmationDialog("Leave this household?", isPresented: $leaving) {
            Button("Leave", role: .destructive) { leave() }
        } message: {
            Text("You stay in your own household, and nothing of yours is deleted.")
        }
        // Once per visit to Playback, for both its language pickers.
        .task(id: pane) { if pane == .playback { languages = await model.trackLanguages() } }
        // A household live event, as a request received or accepted elsewhere, reads them again.
        .task(id: model.live.household) {
            let next = friends ?? FriendsModel(app: model)
            await next.load()
            friends = next
        }
    }

    /// The pane picked. Home's rows and the friends list fill its height; the rest scroll.
    @ViewBuilder
    private func detail(_ profile: Account) -> some View {
        switch pane {
        case .browsing: browsing(profile)
        case .friends:
            if let friends, friends.offered { FriendsView(model: friends).needsServer(.friends) }
        case .credits: CreditsPane()
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    title
                    scrolling(profile)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func scrolling(_ profile: Account) -> some View {
        @Bindable var model = model
        switch pane {
        case .playback:
            SettingRow(title: "Autoplay", detail: "Play what’s up next 10 seconds after a title ends.") {
                Toggle(
                    "Autoplay", isOn: Binding(get: { profile.autoplay ?? true }, set: { save(profile, autoplay: $0) })
                )
                .toggleStyle(.switch)
            }
            skipPicker("Skip forward", profile.skipForward) { save(profile, skipForward: $0) }
            skipPicker("Skip back", profile.skipBack) { save(profile, skipBack: $0) }
            SegmentModePicker(kind: .intro, mode: profile.introSkipMode) { save(profile, introSkip: $0) }
            SegmentModePicker(kind: .credits, mode: profile.creditsSkipMode) { save(profile, creditsSkip: $0) }
            languagePicker("Audio language", profile.audioLanguage, languages?.audio) {
                save(profile, audioLanguage: $0)
            }
            languagePicker("Subtitle language", profile.subtitleLanguage, languages?.subtitle) {
                save(profile, subtitleLanguage: $0)
            }
        case .downloads:
            if let store = model.downloads { DownloadsSection(store: store, profile: profile) }
        case .device:
            SettingRow(
                title: "Remember profile", detail: "Open as the last profile used on this Mac, without Who’s watching."
            ) { Toggle("Remember profile", isOn: $model.profileMemory.remember).toggleStyle(.switch) }
            if model.profileMemory.remember {
                SettingRow(title: "Skip PIN", detail: "Don’t ask for that profile’s PIN when Rabbit Ears opens.") {
                    Toggle("Skip PIN", isOn: $model.profileMemory.skipPin).toggleStyle(.switch)
                }
                .padding(.leading, 20)
            }
            SettingRow(title: "Link a TV", detail: "Sign in a TV with the code it shows.") {
                Button("Link a TV…") { linkingTV = true }.buttonStyle(SecondaryButtonStyle())
            }
        case .household: HouseholdPane(friends: friends)
        case .account: account(profile)
        case .whatsNew: WhatsNewList()
        case .troubleshooting: TroubleshootingPane()
        default: EmptyView()
        }
    }

    private var title: some View { Text(pane.title).font(.system(size: 20, weight: .bold)) }

    /// Hide kids' content for an adult, then Home's rows after Continue watching, each with its switch, dragged
    /// into order.
    private func browsing(_ profile: Account) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            title
            if profile.kind == .adult {
                SettingRow(
                    title: "Hide kids’ content",
                    detail: "Leave movies, shows and channels for kids out of your browsing."
                ) {
                    Toggle(
                        "Hide kids’ content",
                        isOn: Binding(
                            get: { profile.hideKidsContent == true }, set: { save(profile, hideKidsContent: $0) })
                    )
                    .toggleStyle(.switch)
                }
            }
            heading("Home")
            List {
                ForEach(profile.homeRowSettings, id: \.kind) { row in
                    Toggle(
                        row.kind.label,
                        isOn: Binding(
                            get: { row.enabled },
                            set: { on in
                                saveHomeRows(profile) {
                                    $0 = $0.map { $0.kind == row.kind ? .init(kind: $0.kind, enabled: on) : $0 }
                                }
                            })
                    )
                    .toggleStyle(.switch)
                }
                .onMove { from, to in saveHomeRows(profile) { $0.move(fromOffsets: from, toOffset: to) } }
            }
            .accessibilityLabel("Home rows")
            Text("Drag a row to move it. Continue watching is always first.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    /// The avatar card; an adult's account buttons below it, one per row, the destructive ones below a divider.
    @ViewBuilder
    private func account(_ profile: Account) -> some View {
        avatarCard(profile)
        if profile.kind == .adult {
            let admin = profile.isAdmin ? model.endpoint?.resolve("/admin/") : nil
            let rows = PreferencesLayout.account(
                ownPin: model.setsOwnPin, admin: admin != nil, visiting: model.visiting
            ).flatMap { $0 }
            Divider()
            Group {
                ForEach(rows.filter { !$0.isDestructive }, id: \.self) { accountRow($0, admin: admin) }
                Divider()
                ForEach(rows.filter(\.isDestructive), id: \.self) { accountRow($0, admin: admin) }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder
    private func avatarCard(_ profile: Account) -> some View {
        if let avatar = model.avatarSettings {
            HStack(spacing: 14) {
                Avatar(account: profile, size: 64)
                Text(profile.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            if avatar.offersGravatar {
                SettingRow(title: "Use Gravatar") {
                    Toggle(
                        "Use Gravatar",
                        isOn: Binding(
                            get: { avatar.usesGravatar }, set: { on in attempt { try await model.setUseGravatar(on) } })
                    )
                    .toggleStyle(.switch)
                }
            }
            if avatar.showsColors {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Monogram color").font(.system(size: 13, weight: .semibold))
                    ColorSwatches(
                        selection: Binding(
                            get: { profile.color },
                            set: { hex in if let hex { attempt { try await model.setMonogramColor(hex) } } }))
                }
            }
        }
    }

    /// Admin opens the server's admin in the browser; the rest open a sheet or confirm first.
    private func accountRow(_ row: AccountRow, admin: URL?) -> some View {
        SettingRow(title: row.title) {
            Button(row == .admin ? row.title : row.title + "…", role: row.isDestructive ? .destructive : nil) {
                switch row {
                case .password: changingPassword = true
                case .pin: settingPin = true
                case .admin: if let admin { openURL(admin) }
                case .leave: leaving = true
                case .delete: deleting = true
                }
            }
        }
    }

    private func skipPicker(
        _ title: String, _ amount: SkipSeconds, set: @escaping (SkipSeconds) -> Void
    ) -> some View {
        SettingRow(title: title) {
            Picker(title, selection: Binding(get: { amount }, set: set)) {
                ForEach(SkipSeconds.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        }
    }

    private func languagePicker(
        _ title: String, _ current: String?, _ listed: [String]?, set: @escaping (String) -> Void
    ) -> some View {
        SettingRow(title: title) {
            Picker(title, selection: Binding(get: { current ?? "" }, set: set)) {
                Text("Default").tag("")
                ForEach(Account.languageChoices(listed, keeping: current), id: \.self) {
                    Text(Format.language($0)).tag($0)
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(Theme.secondary)
    }

    private func leave() {
        Task {
            do {
                try await model.leaveHousehold()
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }

    private func attempt(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await work()
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }

    private func saveHomeRows(_ profile: Account, _ change: @escaping (inout [HomeRowSetting]) -> Void) {
        Task {
            do {
                try await model.saveHomeRows(of: profile, change)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }

    private func save(
        _ profile: Account, hideKidsContent: Bool? = nil, autoplay: Bool? = nil,
        skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil, introSkip: SkipMode? = nil,
        creditsSkip: SkipMode? = nil, audioLanguage: String? = nil, subtitleLanguage: String? = nil
    ) {
        Task {
            do {
                try await model.savePreferences(
                    for: profile, color: nil, hideKidsContent: hideKidsContent, autoplay: autoplay,
                    skipForward: skipForward, skipBack: skipBack, introSkip: introSkip, creditsSkip: creditsSkip,
                    audioLanguage: audioLanguage, subtitleLanguage: subtitleLanguage)
                error = nil
            } catch {
                self.error = AppError.from(error).localizedDescription
            }
        }
    }
}

extension PreferencesView {
    /// The sections to pick from, a rule between groups.
    private func sections(_ profile: Account) -> some View {
        let groups = PreferencesLayout.sections(
            kid: profile.kind != .adult, downloads: model.downloads != nil, household: model.householdPage != nil,
            friends: friends?.offered == true)
        return List(selection: $pane) {
            ForEach(groups.indices, id: \.self) { index in
                if index > 0 { Divider().selectionDisabled().listRowSeparator(.hidden) }
                ForEach(groups[index], id: \.self) { sectionRow($0) }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("Settings sections")
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 10))
    }

    private func sectionRow(_ section: PreferencesSection) -> some View {
        let received = friends?.waiting ?? 0
        let offers = friends?.householdOffers.count ?? 0
        let count = section == .friends ? received : section == .household ? offers : 0
        return HStack {
            Label {
                Text(section.title)
            } icon: {
                LucideGlyph(section.icon, size: 16).foregroundStyle(section.tint)
            }
            Spacer()
            if count > 0 {
                Text("\(count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.red, in: .capsule)
            }
            if section == .whatsNew { Text(Changelog.version).foregroundStyle(Theme.secondary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            section == .friends && received > 0
                ? "Friends, \(received) waiting"
                : section == .household && offers > 0
                    ? "Household, \(offers) waiting"
                    : section == .whatsNew ? "\(section.title), \(Changelog.version)" : section.title
        )
        .tag(section)
    }
}

struct ColorSwatches: View {
    @Binding var selection: String?

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(26), spacing: 12), count: ProfilePalette.colors.count),
            alignment: .leading, spacing: 12
        ) {
            ForEach(ProfilePalette.colors, id: \.self) { hex in
                let picked = selection?.uppercased() == hex
                Button {
                    selection = hex
                } label: {
                    Circle().fill(Color(hex: ProfilePalette.rgb(hex) ?? 0)).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Theme.primary, lineWidth: picked ? 2 : 0).padding(-3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(hex)")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .padding(3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Monogram color")
    }
}
