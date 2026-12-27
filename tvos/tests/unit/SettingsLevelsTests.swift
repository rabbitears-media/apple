import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Settings as Roku lays it out: the sections, a section'tv settings, a setting'tv choices.
final class SettingsLevelsTests: XCTestCase {
    private let adult = Fixtures.decode(Fixtures.adult, as: Account.self)
    private let kid = Fixtures.decode(Fixtures.kid, as: Account.self)

    private func settings(
        kid: Bool = false, homeRows: [HomeRowSetting.KindPayload] = [.nextUp, .onNow, .recentlyAdded],
        avatar: AvatarSettings? = nil, color: String? = "#2E6B5B", remember: Bool = false, household: Bool = false,
        skipSegments: Bool = true
    ) -> TVSettings {
        var settings = TVSettings()
        settings.kid = kid
        settings.skipSegments = skipSegments
        settings.homeRows = homeRows.map { HomeRowSetting(kind: $0, enabled: $0 != .onNow) }
        settings.skipForward = ._30
        settings.introSkip = .auto
        settings.audioLanguage = "fr"
        settings.audioLanguages = ["en", "FR"]
        settings.avatar = avatar ?? AvatarSettings(profile: self.kid, serverGravatar: false)
        settings.color = color
        settings.remember = ProfileMemory(remember: remember, skipPin: false)
        if household {
            settings.household = HouseholdPage(name: "Avery", adults: [adult], kids: [self.kid], manages: true)
        }
        return settings
    }

    // MARK: What each section holds

    func testSectionsKeepTheTVGroups() {
        XCTAssertEqual(settings().sections, PreferencesLayout.tvSections(kid: false, household: false))
        XCTAssertEqual(settings(kid: true).sections, PreferencesLayout.tvSections(kid: true, household: false))
        XCTAssertEqual(settings(household: true).sections, PreferencesLayout.tvSections(kid: false, household: true))
    }

    func testBrowsingIsHideKidsContentOverHomesRowsAndAKidHasNoHide() {
        XCTAssertEqual(
            settings().rows(.browsing),
            [.hideKidsContent, .homeRow(.nextUp), .homeRow(.onNow), .homeRow(.recentlyAdded)])
        XCTAssertEqual(
            settings(kid: true).rows(.browsing), [.homeRow(.nextUp), .homeRow(.onNow), .homeRow(.recentlyAdded)])
    }

    func testPlaybackThisTVAccountAndHouseholdRows() {
        XCTAssertEqual(
            settings().rows(.playback),
            [.autoplay, .skipForward, .skipBack, .introSkip, .creditsSkip, .audioLanguage, .subtitleLanguage])
        XCTAssertEqual(settings(kid: true).rows(.playback), settings().rows(.playback))
        XCTAssertEqual(
            settings(skipSegments: false).rows(.playback),
            [.autoplay, .skipForward, .skipBack, .audioLanguage, .subtitleLanguage],
            "Intros and Credits only while the server finds them")
        XCTAssertEqual(
            settings(kid: true, skipSegments: false).rows(.playback), settings(skipSegments: false).rows(.playback))
        XCTAssertEqual(settings().rows(.device), [.rememberProfile])
        XCTAssertEqual(settings(remember: true).rows(.device), [.rememberProfile, .skipPin])
        XCTAssertEqual(settings().rows(.account), [.monogramColor])
        var on = adult
        on.useGravatar = true
        XCTAssertEqual(
            settings(avatar: AvatarSettings(profile: on, serverGravatar: true)).rows(.account), [.useGravatar])
        on.useGravatar = false
        XCTAssertEqual(
            settings(avatar: AvatarSettings(profile: on, serverGravatar: true)).rows(.account),
            [.useGravatar, .monogramColor])
        XCTAssertEqual(
            settings(household: true).rows(.household), [.householdName, .member(adult.id), .member(kid.id)])
        for section in [PreferencesSection.credits, .troubleshooting, .whatsNew] {
            XCTAssertEqual(settings().rows(section), [], "\(section)")
        }
    }

    // MARK: What each setting opens

    func testABoxOpensNothingAndAChoiceRowItsList() {
        let tv = settings(remember: true, household: true)
        for box in [TVSetting.hideKidsContent, .autoplay, .useGravatar, .rememberProfile, .skipPin, .householdName] {
            XCTAssertEqual(tv.choices(box), [], "\(box)")
        }
        XCTAssertEqual(tv.choices(.skipForward).map(\.label), ["10 seconds", "20 seconds", "30 seconds", "60 seconds"])
        XCTAssertEqual(tv.choices(.skipForward).map(\.checked), [false, false, true, false])
    }

    func testIntrosAndCreditsListTheModesCheckingTheProfiles() {
        let tv = settings()
        XCTAssertEqual([tv.label(.introSkip), tv.label(.creditsSkip)], ["Intros", "Credits"])
        XCTAssertEqual(tv.choices(.introSkip).map(\.value), [.skipMode(.button), .skipMode(.auto), .skipMode(.off)])
        XCTAssertEqual(tv.choices(.introSkip).map(\.label), ["Show Skip Intro", "Skip automatically", "Off"])
        XCTAssertEqual(tv.choices(.introSkip).map(\.checked), [false, true, false])
        XCTAssertEqual(tv.choices(.creditsSkip).map(\.label), ["Show Skip Credits", "Skip automatically", "Off"])
        XCTAssertEqual(tv.choices(.creditsSkip).map(\.checked), [true, false, false])
    }

    func testALanguageListsDefaultThenTheLibrarysCheckingTheProfilesIgnoringCase() {
        let choices = settings().choices(.audioLanguage)
        XCTAssertEqual(choices.map(\.value), [.language(""), .language("en"), .language("fr")])
        XCTAssertEqual(choices.map(\.label), ["Default", "English", "French"])
        XCTAssertEqual(choices.map(\.checked), [false, false, true])
        XCTAssertEqual(settings().choices(.subtitleLanguage).map(\.checked), [true])
    }

    func testAHomeRowOffersItsBoxAndTheMovesItCanMake() {
        let tv = settings()
        XCTAssertEqual(tv.choices(.homeRow(.nextUp)).map(\.value), [.home(.show), .home(.moveUp), .home(.moveDown)])
        XCTAssertEqual(tv.choices(.homeRow(.nextUp)).map(\.enabled), [true, false, true])
        XCTAssertEqual(tv.choices(.homeRow(.onNow)).map(\.checked), [false, false, false])
        XCTAssertEqual(tv.choices(.homeRow(.recentlyAdded)).map(\.enabled), [true, true, false])
    }

    func testAHomeActionChangesTheRows() {
        var rows = settings().homeRows
        HomeRowAction.moveUp.apply(to: &rows, at: 1)
        XCTAssertEqual(rows.map(\.kind), [.onNow, .nextUp, .recentlyAdded])
        HomeRowAction.moveDown.apply(to: &rows, at: 1)
        XCTAssertEqual(rows.map(\.kind), [.onNow, .recentlyAdded, .nextUp])
        HomeRowAction.show.apply(to: &rows, at: 0)
        XCTAssertEqual(rows.map(\.enabled), [true, true, true])
    }

    func testMonogramColorIsTheGridOfThePaletteWithTheProfilesChecked() {
        let choices = settings(color: "#2e6b5b").choices(.monogramColor)
        XCTAssertEqual(choices.map(\.value), ProfilePalette.colors.map { .color($0) })
        XCTAssertEqual(choices.firstIndex(where: \.checked), 1)
        XCTAssertTrue(TVSetting.monogramColor.isGrid)
        XCTAssertFalse(TVSetting.skipForward.isGrid)
    }

    // MARK: Moving between the levels

    func testRightOnASectionMovesInToItsFirstRowAndBackReturnsToTheSection() {
        let tv = settings()
        var levels = SettingsLevels()
        levels.focused(.section(.playback))
        XCTAssertEqual(levels.right(tv), .rows(.playback))
        XCTAssertEqual(levels.enter(tv), .moved)
        XCTAssertEqual(levels.level, .rows)
        XCTAssertEqual(levels.focus, .row(.autoplay))
        XCTAssertEqual(levels.left, .rows(.playback))
        XCTAssertTrue(levels.leave())
        XCTAssertEqual(levels.level, .sections)
        XCTAssertEqual(levels.focus, .section(.playback))
        XCTAssertEqual(levels.left, .sections)
        XCTAssertFalse(levels.leave(), "Back from the sections leaves Settings")
    }

    func testCreditsWhatsNewAndTroubleshootingOpenAViewOfTheirOwnWithNoPreview() {
        let tv = settings()
        for section in [PreferencesSection.credits, .troubleshooting, .whatsNew] {
            var levels = SettingsLevels()
            levels.focused(.section(section))
            XCTAssertNil(levels.right(tv), "\(section)")
            XCTAssertEqual(levels.enter(tv), .opens(section))
            XCTAssertEqual(levels.level, .sections)
            XCTAssertEqual(levels.move(.right, tv), .opens(section))
        }
    }

    func testTheRightPanelPreviewsTheFocusedSectionThenTheFocusedRowsChoices() {
        let tv = settings()
        var levels = SettingsLevels()
        XCTAssertEqual(levels.right(tv), .rows(.browsing))
        XCTAssertFalse(levels.rightActive)
        levels.focused(.section(.playback))
        _ = levels.enter(tv)
        XCTAssertNil(levels.right(tv), "Autoplay is a box")
        levels.focused(.row(.skipForward))
        XCTAssertEqual(levels.right(tv), .choices(.skipForward))
        XCTAssertFalse(levels.rightActive)
        XCTAssertEqual(levels.enter(tv), .moved)
        XCTAssertEqual(levels.right(tv), .choices(.skipForward))
        XCTAssertTrue(levels.rightActive)
        XCTAssertEqual(levels.left, .rows(.playback))
    }

    func testFocusOutsideTheActivePanelIsIgnored() {
        var levels = SettingsLevels()
        levels.focused(.row(.autoplay))
        levels.focused(.choice(2))
        XCTAssertEqual(levels.focus, .section(.browsing))
    }

    func testABoxRowStaysAndAChoiceOpensOnTheCheckedOneAndBackReturnsToTheRow() {
        let tv = settings()
        var levels = SettingsLevels()
        levels.focused(.section(.playback))
        _ = levels.enter(tv)
        XCTAssertEqual(levels.enter(tv), .stayed)
        XCTAssertEqual(levels.move(.right, tv), .stayed)
        XCTAssertEqual(levels.level, .rows)
        levels.focused(.row(.skipForward))
        XCTAssertEqual(levels.move(.right, tv), .moved)
        XCTAssertEqual(levels.focus, .choice(2))
        levels.focused(.choice(0))
        XCTAssertEqual(levels.focus, .choice(0))
        XCTAssertEqual(levels.enter(tv), .stayed, "nothing deeper")
        XCTAssertEqual(levels.move(.left, tv), .moved)
        XCTAssertEqual(levels.level, .rows)
        XCTAssertEqual(levels.focus, .row(.skipForward))
        XCTAssertEqual(levels.move(.left, tv), .moved)
        XCTAssertEqual(levels.focus, .section(.playback))
        XCTAssertEqual(levels.move(.left, tv), .stayed, "Left at the sections goes nowhere")
        XCTAssertEqual(levels.level, .sections)
    }

    func testAListWithNothingCheckedOpensOnItsFirstEnabledChoice() {
        let tv = settings()
        var levels = SettingsLevels()
        _ = levels.enter(tv)
        levels.focused(.row(.homeRow(.nextUp)))
        _ = levels.enter(tv)
        XCTAssertEqual(levels.focus, .choice(0))
    }

    func testTheBreadcrumbNamesTheWayIn() {
        let tv = settings()
        var levels = SettingsLevels()
        XCTAssertEqual(levels.crumbs(tv), ["Settings"])
        levels.focused(.section(.playback))
        _ = levels.enter(tv)
        XCTAssertEqual(levels.crumbs(tv), ["Settings", "Playback"])
        levels.focused(.row(.skipForward))
        _ = levels.enter(tv)
        XCTAssertEqual(levels.crumbs(tv), ["Settings", "Playback", "Skip forward"])
    }

    func testARowThatGoesAwayLeavesFocusOnTheSectionsLastAndAMoveFollowsItsRow() {
        var tv = settings(remember: true)
        var levels = SettingsLevels()
        levels.focused(.section(.device))
        _ = levels.enter(tv)
        levels.focused(.row(.skipPin))
        tv.remember.remember = false
        levels.refresh(tv)
        XCTAssertEqual(levels.focus, .row(.rememberProfile))

        tv = settings()
        levels = SettingsLevels()
        _ = levels.enter(tv)
        levels.focused(.row(.homeRow(.onNow)))
        _ = levels.enter(tv)
        levels.focused(.choice(1))
        HomeRowAction.moveUp.apply(to: &tv.homeRows, at: 1)
        levels.refresh(tv)
        XCTAssertEqual(levels.focus, .choice(0), "Move up is off at the top, so focus goes to the first enabled")
        XCTAssertEqual(levels.crumbs(tv), ["Settings", "Browsing", "On now"])
    }

    func testAChoiceListThatEmptiesMovesOutToItsRow() {
        var on = adult
        on.useGravatar = false
        var tv = settings(avatar: AvatarSettings(profile: on, serverGravatar: true))
        var levels = SettingsLevels()
        levels.focused(.section(.account))
        _ = levels.enter(tv)
        XCTAssertEqual(levels.focus, .row(.useGravatar))
        levels.focused(.row(.monogramColor))
        _ = levels.enter(tv)
        on.useGravatar = true
        tv.avatar = AvatarSettings(profile: on, serverGravatar: true)
        levels.refresh(tv)
        XCTAssertEqual(levels.level, .rows)
        XCTAssertEqual(levels.focus, .row(.useGravatar))
    }

    // MARK: The color grid

    private func grid(at index: Int, color: String? = nil) -> (SettingsLevels, TVSettings) {
        let tv = settings(color: color ?? ProfilePalette.colors[index])
        var levels = SettingsLevels()
        levels.focused(.section(.account))
        _ = levels.enter(tv)
        _ = levels.enter(tv)
        return (levels, tv)
    }

    func testTheGridOpensOnTheCurrentColor() {
        let (levels, _) = grid(at: 6)
        XCTAssertEqual(levels.focus, .grid)
        XCTAssertEqual(levels.choice, 6)
        XCTAssertEqual(SettingsLevels.columns, 4)
    }

    func testTheGridMovesInTwoDimensionsAndStopsAtItsEdges() {
        struct Move {
            let from: Int
            let direction: SettingsLevels.Direction
            let to: Int
            init(_ from: Int, _ direction: SettingsLevels.Direction, _ to: Int) {
                (self.from, self.direction, self.to) = (from, direction, to)
            }
        }
        let cases: [Move] = [
            Move(0, .right, 1), Move(1, .left, 0), Move(3, .right, 3), Move(7, .right, 7), Move(1, .down, 5),
            Move(5, .up, 1), Move(2, .up, 2), Move(6, .down, 6), Move(5, .left, 4),
        ]
        for move in cases {
            let (from, direction, to) = (move.from, move.direction, move.to)
            let (start, tv) = grid(at: from)
            var levels = start
            XCTAssertEqual(levels.move(direction, tv), .stayed, "\(from) \(direction)")
            XCTAssertEqual(levels.choice, to, "\(from) \(direction)")
            XCTAssertEqual(levels.level, .choices)
        }
    }

    func testLeftFromTheFirstColumnMovesOutToTheRow() {
        for from in [0, 4] {
            let (start, tv) = grid(at: from)
            var levels = start
            XCTAssertEqual(levels.move(.left, tv), .moved)
            XCTAssertEqual(levels.level, .rows)
            XCTAssertEqual(levels.focus, .row(.monogramColor))
        }
    }

    func testDownIntoAShorterLastRowLandsOnItsLastDisc() {
        XCTAssertEqual(SettingsLevels.gridMove(from: 3, .down, count: 6), 5)
        XCTAssertEqual(SettingsLevels.gridMove(from: 0, .down, count: 6), 4)
        XCTAssertEqual(SettingsLevels.gridMove(from: 5, .right, count: 6), 5)
        XCTAssertEqual(SettingsLevels.gridMove(from: 5, .up, count: 6), 1)
        XCTAssertNil(SettingsLevels.gridMove(from: 4, .left, count: 6))
    }

    func testAListLeavesUpAndDownToTheFocusEngine() {
        let tv = settings()
        var levels = SettingsLevels()
        XCTAssertEqual(levels.move(.down, tv), .stayed)
        XCTAssertEqual(levels.focus, .section(.browsing))
    }
}
