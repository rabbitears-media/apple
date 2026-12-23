/// A row of Preferences' Account page.
public enum AccountRow: Sendable {
    case password, pin, admin, leave, delete

    public var title: String {
        switch self {
        case .password: "Password"
        case .pin: "PIN"
        case .admin: "Admin"
        case .leave: "Leave this household"
        case .delete: "Delete account"
        }
    }

    /// Leaving and deleting, which confirm first.
    public var isDestructive: Bool { self == .leave || self == .delete }
}

/// What of Settings a profile sees, in the groups the pages draw, with no group empty.
public enum PreferencesLayout {
    /// The list on an iPhone, iPad or Mac: `downloads` where this device downloads, `household` for an adult
    /// with one to show, `friends` where Friends is offered. A kid has no Downloads and Account alone in the
    /// middle group.
    public static func sections(kid: Bool, downloads: Bool, household: Bool, friends: Bool) -> [[PreferencesSection]] {
        [
            [.browsing] + (downloads && !kid ? [.downloads] : []) + [.playback],
            kid
                ? [.account]
                : [.account] + (friends ? [.friends] : []) + (household ? [.household] : []) + [.device],
            [.credits, .troubleshooting, .whatsNew],
        ]
    }

    /// The list on an Apple TV: no Downloads or Friends; Household where an adult has one to show; This TV
    /// for an adult; a kid's middle group is Account alone.
    public static func tvSections(kid: Bool, household: Bool) -> [[PreferencesSection]] {
        [
            [.browsing, .playback],
            kid ? [.account] : [.account] + (household ? [.household] : []) + [.device],
            [.credits, .troubleshooting, .whatsNew],
        ]
    }

    /// The Account page: `ownPin` where the profile sets its own PIN, `admin`
    /// where it administers the server, `visiting` where it is a household's guest.
    public static func account(ownPin: Bool, admin: Bool, visiting: Bool) -> [[AccountRow]] {
        [[.password] + (ownPin ? [.pin] : []) + (visiting ? [.leave] : []), admin ? [.admin] : [], [.delete]]
            .filter { !$0.isEmpty }
    }
}
