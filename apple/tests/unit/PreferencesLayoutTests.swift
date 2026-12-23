import XCTest

@testable import RabbitEarsKit

/// Which of Settings' sections a profile sees, in the groups the list draws.
final class PreferencesLayoutTests: XCTestCase {
    func testAnAdultSeesThreeGroupsEachAlphabetical() {
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: true, household: true, friends: true),
            [
                [.browsing, .downloads, .playback], [.account, .friends, .household, .device],
                [.credits, .troubleshooting, .whatsNew],
            ])
    }

    func testWithoutDownloadsHouseholdOrFriendsTheirRowsGoAndTheirGroupsStay() {
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: false, household: false, friends: false),
            [[.browsing, .playback], [.account, .device], [.credits, .troubleshooting, .whatsNew]])
        XCTAssertEqual(
            PreferencesLayout.sections(kid: false, downloads: true, household: false, friends: true),
            [
                [.browsing, .downloads, .playback], [.account, .friends, .device],
                [.credits, .troubleshooting, .whatsNew],
            ])
    }

    func testAKidHasAccountAloneInTheMiddleAndDownloadsWhereThereAreSome() {
        for offered in [true, false] {
            XCTAssertEqual(
                PreferencesLayout.sections(kid: true, downloads: offered, household: offered, friends: offered),
                [
                    [.browsing] + (offered ? [.downloads] : []) + [.playback], [.account],
                    [.credits, .troubleshooting, .whatsNew],
                ])
        }
    }

    func testATVHasNoDownloadsOrFriendsAndAKidAccountAlone() {
        XCTAssertEqual(
            PreferencesLayout.tvSections(kid: false, household: true),
            [[.browsing, .playback], [.account, .household, .device], [.credits, .troubleshooting, .whatsNew]])
        XCTAssertEqual(
            PreferencesLayout.tvSections(kid: false, household: false),
            [[.browsing, .playback], [.account, .device], [.credits, .troubleshooting, .whatsNew]])
        for household in [true, false] {
            XCTAssertEqual(
                PreferencesLayout.tvSections(kid: true, household: household),
                [[.browsing, .playback], [.account], [.credits, .troubleshooting, .whatsNew]])
        }
    }

    func testEverySectionCaseSitsInOneOfTheDrawnGroups() {
        let drawn = PreferencesLayout.sections(kid: false, downloads: true, household: true, friends: true).flatMap {
            $0
        }
        XCTAssertEqual(Set(drawn), Set(PreferencesSection.allCases))
        XCTAssertEqual(drawn, PreferencesSection.allCases)
    }

    func testTitlesAreThePagesNames() {
        XCTAssertEqual(
            PreferencesSection.allCases.map(\.title),
            [
                "Browsing", "Downloads", "Playback", "Account", "Friends", "Household", Self.device, "Credits",
                "Troubleshooting", "What\u{2019}s new",
            ])
    }

    func testEachSectionHasItsIconAndItsGroupsColor() {
        let icons: [PreferencesSection: LucideIcon] = [
            .browsing: .layoutGrid, .downloads: .download, .playback: .circlePlay, .account: .circleUserRound,
            .friends: .usersRound, .household: .house, .device: .monitorSmartphone, .credits: .scrollText,
            .troubleshooting: .wrench, .whatsNew: .sparkles,
        ]
        for section in PreferencesSection.allCases { XCTAssertEqual(section.icon, icons[section], "\(section)") }
        XCTAssertEqual(PreferencesSection.thisTVIcon, .tv)
        let tints: [PreferencesSection: UInt32] = [
            .browsing: 0x7FB0E8, .downloads: 0x7FB0E8, .playback: 0x7FB0E8, .account: 0xF2B33D, .friends: 0xF2B33D,
            .household: 0xF2B33D, .device: 0xF2B33D, .credits: 0xC7C7CC, .troubleshooting: 0xC7C7CC,
            .whatsNew: 0xC7C7CC,
        ]
        for section in PreferencesSection.allCases { XCTAssertEqual(section.tintRGB, tints[section], "\(section)") }
    }

    private static var device: String {
        #if os(tvOS)
            "This TV"
        #else
            "This device"
        #endif
    }
}
