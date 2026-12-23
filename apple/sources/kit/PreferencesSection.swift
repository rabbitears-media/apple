import SwiftUI

/// A page of Settings, in the order the full list draws them: three groups, each alphabetical. Each device
/// lists those it offers; see `PreferencesLayout`.
public enum PreferencesSection: CaseIterable, Hashable, Sendable {
    case browsing, downloads, playback
    case account, friends, household, device
    case credits, troubleshooting, whatsNew

    public var title: String {
        switch self {
        case .browsing: "Browsing"
        case .downloads: "Downloads"
        case .playback: "Playback"
        case .account: "Account"
        case .friends: "Friends"
        case .household: "Household"
        case .device:
            #if os(tvOS)
                "This TV"
            #else
                "This device"
            #endif
        case .credits: "Credits"
        case .troubleshooting: "Troubleshooting"
        case .whatsNew: "What\u{2019}s new"
        }
    }

    public var icon: LucideIcon {
        switch self {
        case .browsing: .layoutGrid
        case .downloads: .download
        case .playback: .circlePlay
        case .account: .circleUserRound
        case .friends: .usersRound
        case .household: .house
        case .device: .monitorSmartphone
        case .credits: .scrollText
        case .troubleshooting: .wrench
        case .whatsNew: .sparkles
        }
    }

    /// The icon of `device` on an Apple TV, where it reads "This TV".
    public static let thisTVIcon = LucideIcon.tv

    /// The row's glyph on this device.
    public var deviceIcon: LucideIcon {
        #if os(tvOS)
            self == .device ? Self.thisTVIcon : icon
        #else
            icon
        #endif
    }

    /// 0xRRGGBB of the glyph, one color for each of the three groups.
    public var tintRGB: UInt32 {
        switch self {
        case .browsing, .downloads, .playback: 0x7FB0E8
        case .account, .friends, .household, .device: 0xF2B33D
        case .credits, .troubleshooting, .whatsNew: 0xC7C7CC
        }
    }

    public var tint: Color { Color(hex: tintRGB) }
}
