import XCTest

@MainActor
final class SearchUITests: XCTestCase {
    /// A song chosen in Search plays alone: "in" finds Opening and Second Wind, and Opening ends without Second Wind
    /// following it.
    func testASongChosenInSearchPlaysAlone() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        let (_, tap) = home(app, demo)
        tap(app.buttons["Search"].firstMatch)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("in")
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Second Wind'")).firstMatch
                .waitForExistence(timeout: 15), "the search did not find both songs")
        tap(
            app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'Opening' AND NOT label BEGINSWITH 'Now playing'")
            ).firstMatch)
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "the song did not play")
        XCTAssertTrue(chip.label.hasPrefix("Now playing: Opening"), "played \(chip.label)")
        // Each fixture song lasts 3 seconds.
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if chip.exists { XCTAssertTrue(chip.label.hasPrefix("Now playing: Opening"), "went on to \(chip.label)") }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}
