import XCTest

/// Settings' levels through the real remote: Right and Select move in, Left and Back out, focus returning
/// to where it came from; Back from the sections leaves.
@MainActor
final class SettingsUITests: XCTestCase {
    func testTheRemoteMovesInAndOutOfTheLevels() throws {
        let app = try settings()
        defer { app.terminate() }
        let playback = app.buttons["settings-playback"]
        focus(playback, in: app)
        XCTAssertFalse(app.buttons["setting-autoplay"].exists, "the preview took focus's reach")

        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["setting-autoplay"].wait(for: \.hasFocus, toEqual: true, timeout: 5))
        XCTAssertFalse(playback.exists, "the sections stayed in focus's reach")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["setting-autoplay"].hasFocus, "Right on a box moved")

        let skip = app.buttons["setting-skipForward"]
        focus(skip, in: app)
        XCUIRemote.shared.press(.right)
        let choice = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'setting-choice-' AND hasFocus == true")
        ).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "Right did not open the amounts")
        XCTAssertFalse(skip.exists, "the settings stayed in focus's reach")
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(skip.wait(for: \.hasFocus, toEqual: true, timeout: 5), "Left did not return to the row")

        XCUIRemote.shared.press(.select)
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "Select did not open the amounts")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(skip.wait(for: \.hasFocus, toEqual: true, timeout: 5), "Back did not return to the row")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(playback.wait(for: \.hasFocus, toEqual: true, timeout: 5), "Back did not return to Playback")
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(playback.hasFocus, "Left at the sections moved")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(playback.waitForNonExistence(timeout: 5), "Back from the sections stayed in Settings")
    }

    func testWhatsNewOpensItsOwnViewAndBackReturnsToIt() throws {
        let app = try settings()
        defer { app.terminate() }
        let whatsNew = app.buttons["settings-whatsNew"]
        select(whatsNew, in: app)
        XCTAssertTrue(whatsNew.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["What\u{2019}s new"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(whatsNew.wait(for: \.hasFocus, toEqual: true, timeout: 5))
    }

    /// The demo profile's Settings, from the profile's menu on the bar, with focus on its first section.
    private func settings() throws -> XCUIApplication {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        select(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile: '")).firstMatch, in: app)
        select(app.buttons["Settings"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["settings-browsing"].wait(for: \.hasFocus, toEqual: true, timeout: 10))
        return app
    }
}
