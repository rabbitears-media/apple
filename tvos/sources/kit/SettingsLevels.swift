import RabbitEarsAPI

/// A row of a section of Settings on Apple TV.
public enum TVSetting: Hashable, Sendable {
    case hideKidsContent
    case homeRow(HomeRowSetting.KindPayload)
    case autoplay, skipForward, skipBack, introSkip, creditsSkip, audioLanguage, subtitleLanguage
    case useGravatar, monogramColor
    case rememberProfile, skipPin
    /// Household's rows, which only list.
    case householdName
    case member(UID)

    /// Its choices are discs in rows of `SettingsLevels.columns`, not a list.
    public var isGrid: Bool { self == .monogramColor }
}

/// What a Home row's list does to the row.
public enum HomeRowAction: Hashable, Sendable {
    case show, moveUp, moveDown

    public var label: String {
        switch self {
        case .show: "Show on Home"
        case .moveUp: "Move up"
        case .moveDown: "Move down"
        }
    }

    public func apply(to rows: inout [HomeRowSetting], at index: Int) {
        switch self {
        case .show: rows[index].enabled.toggle()
        case .moveUp: rows.swapAt(index, index - 1)
        case .moveDown: rows.swapAt(index, index + 1)
        }
    }
}

/// One choice of a setting's list. For a Home row's `show`, `checked` is its box.
public struct TVChoice: Hashable, Sendable {
    public enum Value: Hashable, Sendable {
        case skip(SkipSeconds)
        case skipMode(SkipMode)
        /// Blank is the profile's default.
        case language(String)
        case home(HomeRowAction)
        /// `#RRGGBB` of `ProfilePalette`.
        case color(String)
    }

    public let value: Value
    public let label: String
    public let checked: Bool
    public var enabled = true
}

/// What the active profile's Settings hold on this Apple TV, under the rules every client keeps.
public struct TVSettings: Equatable, Sendable {
    public var kid = false
    public var hidesKids = false
    public var autoplay = true
    public var homeRows: [HomeRowSetting] = []
    public var skipForward = SkipSeconds.standard
    public var skipBack = SkipSeconds.standard
    public var introSkip = SkipMode.button
    public var creditsSkip = SkipMode.button
    /// The server finds intros and credits; Intros and Credits list only then.
    public var skipSegments = false
    public var audioLanguage: String?
    public var subtitleLanguage: String?
    /// The library's languages; nil until they load.
    public var audioLanguages: [String]?
    public var subtitleLanguages: [String]?
    /// Nil before a profile is active.
    public var avatar: AvatarSettings?
    public var color: String?
    public var remember = ProfileMemory(remember: false, skipPin: false)
    /// An adult's household; nil for a kid.
    public var household: HouseholdPage?

    public init() {}

    public var sections: [[PreferencesSection]] {
        PreferencesLayout.tvSections(kid: kid, household: household != nil)
    }

    public func rows(_ section: PreferencesSection) -> [TVSetting] {
        switch section {
        case .browsing: (kid ? [] : [.hideKidsContent]) + homeRows.map { .homeRow($0.kind) }
        case .playback:
            [.autoplay, .skipForward, .skipBack] + (skipSegments ? [.introSkip, .creditsSkip] : [])
                + [.audioLanguage, .subtitleLanguage]
        case .account:
            avatar.map { ($0.offersGravatar ? [.useGravatar] : []) + ($0.showsColors ? [.monogramColor] : []) } ?? []
        case .device: [.rememberProfile] + (remember.remember ? [.skipPin] : [])
        case .household:
            household.map { [.householdName] + ($0.adults + $0.kids).map { .member($0.id) } } ?? []
        case .downloads, .friends, .credits, .troubleshooting, .whatsNew: []
        }
    }

    /// The list a row opens; none for a box or a row that only lists.
    public func choices(_ setting: TVSetting) -> [TVChoice] {
        switch setting {
        case .skipForward: return skips(skipForward)
        case .skipBack: return skips(skipBack)
        case .introSkip: return modes(introSkip, for: .intro)
        case .creditsSkip: return modes(creditsSkip, for: .credits)
        case .audioLanguage: return languages(audioLanguage, audioLanguages)
        case .subtitleLanguage: return languages(subtitleLanguage, subtitleLanguages)
        case .homeRow(let kind): return homeActions(kind)
        case .monogramColor:
            return ProfilePalette.colors.enumerated().map { index, hex in
                TVChoice(value: .color(hex), label: "Color \(index + 1)", checked: color?.uppercased() == hex)
            }
        case .hideKidsContent, .autoplay, .useGravatar, .rememberProfile, .skipPin, .householdName, .member: return []
        }
    }

    public func label(_ setting: TVSetting) -> String {
        switch setting {
        case .homeRow(let kind): kind.label
        case .householdName: household?.name ?? ""
        case .member(let id): household.flatMap { ($0.adults + $0.kids).first { $0.id == id }?.name } ?? ""
        default: Self.titles[setting] ?? ""
        }
    }

    private static let titles: [TVSetting: String] = [
        .hideKidsContent: "Hide kids\u{2019} content", .autoplay: "Autoplay", .skipForward: "Skip forward",
        .skipBack: "Skip back", .introSkip: "Intros", .creditsSkip: "Credits", .audioLanguage: "Audio language",
        .subtitleLanguage: "Subtitle language",
        .useGravatar: "Use Gravatar", .monogramColor: "Monogram color", .rememberProfile: "Remember profile",
        .skipPin: "Skip PIN",
    ]

    private func homeActions(_ kind: HomeRowSetting.KindPayload) -> [TVChoice] {
        guard let index = homeRows.firstIndex(where: { $0.kind == kind }) else { return [] }
        return [
            TVChoice(value: .home(.show), label: HomeRowAction.show.label, checked: homeRows[index].enabled),
            TVChoice(value: .home(.moveUp), label: HomeRowAction.moveUp.label, checked: false, enabled: index > 0),
            TVChoice(
                value: .home(.moveDown), label: HomeRowAction.moveDown.label, checked: false,
                enabled: index < homeRows.count - 1),
        ]
    }

    private func skips(_ current: SkipSeconds) -> [TVChoice] {
        SkipSeconds.allCases.map { TVChoice(value: .skip($0), label: $0.label, checked: $0 == current) }
    }

    private func modes(_ current: SkipMode, for kind: MediaSegment.KindPayload) -> [TVChoice] {
        SkipMode.allCases.map { TVChoice(value: .skipMode($0), label: $0.label(for: kind), checked: $0 == current) }
    }

    private func languages(_ current: String?, _ listed: [String]?) -> [TVChoice] {
        [TVChoice(value: .language(""), label: "Default", checked: current?.isEmpty != false)]
            + Account.languageChoices(listed, keeping: current).map {
                TVChoice(value: .language($0), label: Format.language($0), checked: $0 == current)
            }
    }
}

/// Settings' three levels, as Roku lays them out: the sections, a section's settings, then the choices a
/// setting opens. The left panel holds the level focus is on, or the settings while their choices have it;
/// the right previews, dimmed and out of focus's reach, what the focused row opens, and holds the choices
/// at the last level. Right or Select moves in, Left or Back out; Back from the sections leaves Settings.
public struct SettingsLevels: Equatable, Sendable {
    public enum Level: Int, Sendable { case sections, rows, choices }
    /// What has the remote's focus; `grid` is the color grid, one control whose disc is `choice`.
    public enum Focus: Hashable, Sendable {
        case section(PreferencesSection)
        case row(TVSetting)
        case choice(Int)
        case grid
    }
    public enum Panel: Equatable, Sendable {
        case sections
        case rows(PreferencesSection)
        case choices(TVSetting)
    }
    public enum Entry: Equatable, Sendable {
        case moved
        /// A section shown by a view of its own, which the caller opens.
        case opens(PreferencesSection)
        case stayed
    }
    public enum Direction: Sendable { case up, down, left, right }

    public static let columns = 4
    static let ownViews: Set<PreferencesSection> = [.credits, .troubleshooting, .whatsNew]

    public private(set) var level = Level.sections
    public private(set) var section = PreferencesSection.browsing
    public private(set) var row: TVSetting?
    public private(set) var choice = 0

    public init() {}

    public var focus: Focus {
        switch level {
        case .sections: .section(section)
        case .rows: row.map(Focus.row) ?? .section(section)
        case .choices: row?.isGrid == true ? .grid : .choice(choice)
        }
    }

    public var left: Panel { level == .sections ? .sections : .rows(section) }

    /// Nil where nothing shows on the right: a section with a view of its own, or a box.
    public func right(_ settings: TVSettings) -> Panel? {
        guard level != .sections else { return settings.rows(section).isEmpty ? nil : .rows(section) }
        guard let row, !settings.choices(row).isEmpty else { return nil }
        return .choices(row)
    }

    public var rightActive: Bool { level == .choices }

    public func crumbs(_ settings: TVSettings) -> [String] {
        var crumbs = ["Settings"]
        if level != .sections { crumbs.append(section.title) }
        if level == .choices, let row { crumbs.append(settings.label(row)) }
        return crumbs
    }

    /// Follows the remote's focus within the active panel; focus anywhere else changes nothing.
    public mutating func focused(_ focus: Focus) {
        switch (level, focus) {
        case (.sections, .section(let section)): self.section = section
        case (.rows, .row(let row)): self.row = row
        case (.choices, .choice(let choice)): self.choice = choice
        default: break
        }
    }

    /// Right or Select: a section to its first setting, a setting with a list to its checked choice, else its
    /// first enabled one.
    public mutating func enter(_ settings: TVSettings) -> Entry {
        switch level {
        case .sections:
            if Self.ownViews.contains(section) { return .opens(section) }
            guard let first = settings.rows(section).first else { return .stayed }
            (level, row) = (.rows, first)
        case .rows:
            guard let row else { return .stayed }
            let choices = settings.choices(row)
            guard !choices.isEmpty else { return .stayed }
            level = .choices
            choice = choices.firstIndex { $0.checked && $0.enabled } ?? choices.firstIndex(where: \.enabled) ?? 0
        case .choices:
            return .stayed
        }
        return .moved
    }

    /// Back or Left: out a level, focus returning to the row or section it came from; false from the
    /// sections, which leaves Settings.
    public mutating func leave() -> Bool {
        switch level {
        case .sections: return false
        case .rows: (level, row) = (.sections, nil)
        case .choices: (level, choice) = (.rows, 0)
        }
        return true
    }

    /// A direction on the remote. Up and Down in a list are the focus engine's; in the grid each moves a
    /// disc, and Left from its first column moves out.
    public mutating func move(_ direction: Direction, _ settings: TVSettings) -> Entry {
        if level == .choices, row?.isGrid == true, let row {
            guard let next = Self.gridMove(from: choice, direction, count: settings.choices(row).count) else {
                _ = leave()
                return .moved
            }
            choice = next
            return .stayed
        }
        switch direction {
        case .left: return leave() ? .moved : .stayed
        case .right: return enter(settings)
        case .up, .down: return .stayed
        }
    }

    /// The disc a direction reaches in a grid of `count`; nil for Left from the first column. Every other
    /// edge holds, and Down into a shorter last row lands on its last disc.
    public static func gridMove(from index: Int, _ direction: Direction, count: Int) -> Int? {
        let lastRow = (count - 1) / columns
        switch direction {
        case .left: return index % columns == 0 ? nil : index - 1
        case .right: return index % columns == columns - 1 || index + 1 >= count ? index : index + 1
        case .up: return index >= columns ? index - columns : index
        case .down: return index / columns < lastRow ? min(index + columns, count - 1) : index
        }
    }

    /// After the settings change: a row that went away leaves focus on the section's last, a list that
    /// emptied moves out to its row, and a choice turned off gives focus to the first enabled one.
    public mutating func refresh(_ settings: TVSettings) {
        guard level != .sections else { return }
        guard settings.sections.joined().contains(section) else {
            (level, section, row) = (.sections, settings.sections.first?.first ?? .browsing, nil)
            return
        }
        let rows = settings.rows(section)
        guard let last = rows.last else {
            (level, row) = (.sections, nil)
            return
        }
        guard let row, rows.contains(row) else {
            (level, row) = (.rows, last)
            return
        }
        guard level == .choices else { return }
        let choices = settings.choices(row)
        if choices.isEmpty {
            level = .rows
        } else if !choices.indices.contains(choice) || !choices[choice].enabled {
            choice = choices.firstIndex(where: \.enabled) ?? 0
        }
    }
}
