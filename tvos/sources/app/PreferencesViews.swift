import RabbitEarsAPI
import RabbitEarsKit
import SwiftUI

/// Settings, laid out as Roku's, a level at a time as `SettingsLevels` moves: the left panel holds the
/// level with focus, or the settings while their choices have it; the right previews, dimmed and out of
/// focus's reach, what the focused row opens, and holds the choices once they have focus. Select on a box
/// saves it; a choice saves and its list stays open.
struct PreferencesView: View {
    @Environment(AppModel.self) private var model
    @Environment(Browser.self) private var browser
    @State private var levels = SettingsLevels()
    @FocusState private var focus: SettingsLevels.Focus?
    @State private var languages: TrackLanguages?
    /// Why a row last failed to save, in its detail's place.
    @State private var errors: [TVSetting: String] = [:]

    var body: some View {
        let settings = TVSettings(model: model, languages: languages)
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(crumbs: levels.crumbs(settings))
            HStack(alignment: .top, spacing: 56) {
                panel(levels.left, settings, active: !levels.rightActive)
                    .frame(width: levels.level == .sections ? 600 : 960)
                if let right = levels.right(settings) {
                    panel(right, settings, active: levels.rightActive)
                        .opacity(levels.rightActive ? 1 : 0.55)
                        .accessibilityHidden(!levels.rightActive)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 40)
            .animation(.easeOut(duration: 0.2), value: levels.level)
        }
        .padding(Theme.safeArea)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.ground)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .defaultFocus($focus, levels.focus)
        .onChange(of: focus) { _, focus in if let focus { levels.focused(focus) } }
        .onChange(of: levels.focus) { _, target in focus = target }
        .onChange(of: settings) { _, settings in levels.refresh(settings) }
        .onMoveCommand { direction in
            switch direction {
            case .left: perform(levels.move(.left, settings))
            case .right: perform(levels.move(.right, settings))
            case .up: perform(levels.move(.up, settings))
            case .down: perform(levels.move(.down, settings))
            @unknown default: break
            }
        }
        // Nil at the sections, where Back leaves Settings.
        .onExitCommand(perform: levels.level == .sections ? nil : { _ = levels.leave() })
        .task { languages = await model.trackLanguages() }
    }

    private func perform(_ entry: SettingsLevels.Entry) {
        if case .opens(let section) = entry { browser.open(.preferencesSection(section)) }
    }

    @ViewBuilder
    private func panel(_ panel: SettingsLevels.Panel, _ settings: TVSettings, active: Bool) -> some View {
        switch panel {
        case .sections: sections(settings, active: active)
        case .rows(let section): rows(section, settings, active: active)
        case .choices(let setting): choices(setting, settings, active: active)
        }
    }

    // MARK: The sections

    private func sections(_ settings: TVSettings, active: Bool) -> some View {
        SettingsPanel {
            ForEach(Array(settings.sections.enumerated()), id: \.offset) { index, group in
                if index > 0 { SettingsRule() }
                ForEach(group, id: \.self) { section in
                    control(.section(section), active: active) {
                        levels.focused(.section(section))
                        perform(levels.enter(settings))
                    } label: {
                        SettingsRow(label: section.title) {
                            LucideGlyph(section.deviceIcon, size: 30).foregroundStyle(section.tint)
                        } trailing: {
                            if section == .whatsNew {
                                Text(Changelog.version).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                            }
                            LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: A section's settings

    private func rows(_ section: PreferencesSection, _ settings: TVSettings, active: Bool) -> some View {
        let rows = settings.rows(section)
        return SettingsPanel {
            if section == .account, let profile = model.activeProfile { AccountHeading(profile: profile) }
            ForEach(rows, id: \.self) { setting in
                caption(before: setting, in: rows, settings)
                row(setting, settings, active: active)
            }
            if section == .browsing, rows.contains(where: { if case .homeRow = $0 { true } else { false } }) {
                SettingsCaption(text: "Continue watching is always first.")
            }
        }
    }

    /// Home's caption over its rows, and Household's over its adults and its kids.
    @ViewBuilder
    private func caption(before setting: TVSetting, in rows: [TVSetting], _ settings: TVSettings) -> some View {
        let index = rows.firstIndex(of: setting) ?? 0
        let previous = index > 0 ? rows[index - 1] : nil
        switch (setting, previous) {
        case (.homeRow, .homeRow): EmptyView()
        case (.homeRow, _): SettingsCaption(text: "Home")
        case (.member(let id), _):
            if let page = settings.household {
                if page.adults.first?.id == id { SettingsCaption(text: "Adults") }
                if page.kids.first?.id == id { SettingsCaption(text: "Kids") }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func row(_ setting: TVSetting, _ settings: TVSettings, active: Bool) -> some View {
        let label = settings.label(setting)
        let error = errors[setting]
        control(.row(setting), active: active) {
            select(setting, settings)
        } label: {
            if let box = box(setting, settings) {
                SettingsRow(label: label, detail: box.detail, error: error) { BoxGlyph(on: box.on) }
                    .accessibilityValue(box.on ? "On" : "Off")
            } else if let value = value(setting, settings) {
                SettingsRow(label: label, detail: value.detail, error: error) {
                    EmptyView()
                } trailing: {
                    Text(value.shown).font(.system(size: 26)).foregroundStyle(Theme.secondary)
                    LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary)
                }
                .accessibilityValue(value.shown)
            } else {
                other(setting, label, settings, error: error)
            }
        }
    }

    /// A box row's state and what it does.
    private func box(_ setting: TVSetting, _ settings: TVSettings) -> (on: Bool, detail: String?)? {
        switch setting {
        case .hideKidsContent:
            (settings.hidesKids, "Movies, shows and YouTube channels for kids stay out of your browsing.")
        case .autoplay: (settings.autoplay, "Play what\u{2019}s up next 10 seconds after a title ends.")
        case .useGravatar: (settings.avatar?.usesGravatar == true, nil)
        case .rememberProfile:
            (
                settings.remember.remember,
                "Open as the last profile used on this Apple TV, without Who\u{2019}s watching."
            )
        case .skipPin:
            (settings.remember.skipPin, "Don\u{2019}t ask for that profile\u{2019}s PIN when Rabbit Ears opens.")
        default: nil
        }
    }

    /// A list row's current choice and what it does.
    private func value(_ setting: TVSetting, _ settings: TVSettings) -> (shown: String, detail: String?)? {
        switch setting {
        case .skipForward: (settings.skipForward.label, "How far a click right on the remote jumps.")
        case .skipBack: (settings.skipBack.label, "How far a click left on the remote jumps.")
        case .audioLanguage: (language(settings.audioLanguage), nil)
        case .subtitleLanguage: (language(settings.subtitleLanguage), nil)
        default: nil
        }
    }

    @ViewBuilder
    private func other(_ setting: TVSetting, _ label: String, _ settings: TVSettings, error: String?) -> some View {
        switch setting {
        case .homeRow(let kind):
            SettingsRow(label: label, error: error) {
                BoxGlyph(on: settings.homeRows.first { $0.kind == kind }?.enabled == true)
            } trailing: {
                LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary)
            }
        case .monogramColor:
            SettingsRow(label: label, error: error) {
                EmptyView()
            } trailing: {
                Circle().fill(Color(hex: model.activeProfile.map { PersonFace($0).rgb } ?? 0))
                    .frame(width: 36, height: 36)
                LucideGlyph(.chevronRight, size: 26).foregroundStyle(Theme.secondary)
            }
        case .member(let id):
            let member = settings.household.flatMap { ($0.adults + $0.kids).first { $0.id == id } }
            SettingsRow(label: label) {
                if let member { Avatar(account: member, size: 40) }
            } trailing: {
                if member?.pending == true {
                    Text("Invited").font(.system(size: 26)).foregroundStyle(Theme.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        default:
            SettingsRow(label: label) { EmptyView() }
        }
    }

    private func language(_ code: String?) -> String {
        code.flatMap { $0.isEmpty ? nil : Format.language($0) } ?? "Default"
    }

    // MARK: A setting's choices

    private func choices(_ setting: TVSetting, _ settings: TVSettings, active: Bool) -> some View {
        let choices = settings.choices(setting)
        let label = settings.label(setting)
        return SettingsPanel {
            HStack(spacing: 12) {
                if active { LucideGlyph(.chevronLeft, size: 30).foregroundStyle(Theme.amber) }
                Text(label).font(.system(size: active ? 28 : 24, weight: active ? .bold : .regular))
                    .foregroundStyle(active ? Theme.amber : Theme.secondary)
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
            if setting.isGrid {
                if active {
                    Button {
                        if choices.indices.contains(levels.choice) { choose(choices[levels.choice], setting) }
                    } label: {
                        ColorDiscs(choices: choices, cursor: levels.choice)
                    }
                    .buttonStyle(ColorGridStyle())
                    .focused($focus, equals: .grid)
                    .accessibilityIdentifier(SettingsLevels.Focus.grid.identifier)
                } else {
                    ColorDiscs(choices: choices, cursor: -1)
                }
            } else {
                ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                    control(.choice(index), active: active, enabled: choice.enabled) {
                        choose(choice, setting)
                    } label: {
                        SettingsRow(label: choice.label) {
                            if choice.value == .home(.show) {
                                BoxGlyph(on: choice.checked)
                            } else if choice.checked {
                                LucideGlyph(.check, size: 28).foregroundStyle(Theme.amber)
                            }
                        }
                        .opacity(choice.enabled ? 1 : 0.45)
                        .accessibilityAddTraits(choice.checked ? .isSelected : [])
                    }
                }
            }
        }
    }

    /// A row of the active panel is a button; elsewhere the same row only shows.
    @ViewBuilder
    private func control<Label: View>(
        _ id: SettingsLevels.Focus, active: Bool, enabled: Bool = true, action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if active {
            Button(action: action, label: label)
                .buttonStyle(RowButtonStyle(radius: 16))
                .focused($focus, equals: id)
                .disabled(!enabled)
                .accessibilityIdentifier(id.identifier)
        } else {
            label()
        }
    }

    // MARK: Saving

    /// Select on a box saves it; on a row with a list, moves in.
    private func select(_ setting: TVSetting, _ settings: TVSettings) {
        switch setting {
        case .hideKidsContent:
            save(setting) { try await model.savePreferences(for: $0, color: nil, hideKidsContent: !settings.hidesKids) }
        case .autoplay:
            save(setting) {
                try await model.savePreferences(
                    for: $0, color: nil, hideKidsContent: nil, autoplay: !settings.autoplay)
            }
        case .useGravatar:
            save(setting) { _ in try await model.setUseGravatar(settings.avatar?.usesGravatar != true) }
        case .rememberProfile: model.profileMemory.remember.toggle()
        case .skipPin: model.profileMemory.skipPin.toggle()
        default:
            levels.focused(.row(setting))
            perform(levels.enter(settings))
        }
    }

    private func choose(_ choice: TVChoice, _ setting: TVSetting) {
        switch choice.value {
        case .skip(let amount):
            save(setting) {
                try await model.savePreferences(
                    for: $0, color: nil, hideKidsContent: nil, skipForward: setting == .skipForward ? amount : nil,
                    skipBack: setting == .skipBack ? amount : nil)
            }
        case .language(let code):
            save(setting) {
                try await model.savePreferences(
                    for: $0, color: nil, hideKidsContent: nil,
                    audioLanguage: setting == .audioLanguage ? code : nil,
                    subtitleLanguage: setting == .subtitleLanguage ? code : nil)
            }
        case .home(let action):
            guard case .homeRow(let kind) = setting else { return }
            save(setting) { profile in
                try await model.saveHomeRows(of: profile) { rows in
                    if let index = rows.firstIndex(where: { $0.kind == kind }) { action.apply(to: &rows, at: index) }
                }
            }
        case .color(let hex):
            save(setting) { _ in try await model.setMonogramColor(hex) }
        }
    }

    private func save(_ setting: TVSetting, _ change: @escaping (Account) async throws -> Void) {
        guard let profile = model.activeProfile else { return }
        Task {
            do {
                try await change(profile)
                errors[setting] = nil
            } catch {
                errors[setting] = AppError.from(error).localizedDescription
            }
        }
    }
}

/// A box's glyph: ticked in the accent while on.
private struct BoxGlyph: View {
    let on: Bool

    var body: some View {
        LucideGlyph(on ? .squareCheckFilled : .square, size: 34).foregroundStyle(on ? Theme.amber : Theme.secondary)
    }
}

extension SettingsLevels.Focus {
    /// For UI tests: `settings-playback`, `setting-skipForward`, `setting-choice-2`, `setting-colors`.
    var identifier: String {
        switch self {
        case .section(let section): "settings-\(section)"
        case .row(let setting): "setting-\(setting)"
        case .choice(let index): "setting-choice-\(index)"
        case .grid: "setting-colors"
        }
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

/// A section of Settings with a view of its own, as on Roku: Credits, What's new, Troubleshooting.
struct PreferencesSectionView: View {
    let section: PreferencesSection

    var body: some View {
        switch section {
        case .credits: SettingsCreditsView()
        case .whatsNew: SettingsScreen(title: section.title) { WhatsNewList() }
        case .troubleshooting: SettingsScreen(title: section.title) { TroubleshootingList() }
        case .browsing, .downloads, .playback, .account, .friends, .household, .device: EmptyView()
        }
    }
}
