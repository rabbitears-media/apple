import XCTest

/// The top bar and Home's hero art, through the real remote and the screen's own pixels.
@MainActor
final class ShellUITests: XCTestCase {
    /// Theme.ground, which the gutter left of every shelf shows wherever the hero art does not reach.
    private let ground = [0x1C, 0x1C, 0x1E]

    func testHomesHeroArtStaysInItsBandAndScrollsAway() throws {
        let app = try home()
        defer { app.terminate() }
        try assertGround(30, 850, of: app, "below the hero’s 760-point band")
        // At the last shelf, focus stops moving down.
        var at = focused(in: app).frame
        for _ in 0..<12 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 1)
            let next = focused(in: app).frame
            if next == at { break }
            at = next
        }
        try assertGround(30, 300, of: app, "the hero scrolled away with Home")
        try assertGround(30, 600, of: app, "the hero scrolled away with Home")
    }

    /// Down from the tab lands on the hero or the shelf under it, as where the tab sits decides; Up passes the hero.
    func testUpFromHomesHeroReachesTheHomeTab() throws {
        let app = try home()
        defer { app.terminate() }
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: false, timeout: 5))
        XCTAssertEqual(upToTheBar(app).identifier, "section-home", "Up reached another tab")
    }

    func testUpFromDeepInMoviesReachesTheMoviesTabAndStaysOnMovies() throws {
        let app = try home()
        defer { app.terminate() }
        let movies = app.buttons["section-movies"]
        for _ in 0..<6 where !movies.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(movies.isSelected, "moving along the bar shows Movies")
        for _ in 0..<3 {
            XCUIRemote.shared.press(.down)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertFalse(movies.hasFocus)
        XCTAssertEqual(upToTheBar(app).identifier, "section-movies", "Up reached another tab")
        XCTAssertTrue(movies.isSelected, "landing on the bar keeps Movies")
    }

    /// Moving along the bar and back shows Movies as it was left; choosing Movies starts it over on its first view.
    func testMoviesKeepsItsViewAcrossTabsAndChoosingItStartsItOver() throws {
        let app = try home()
        defer { app.terminate() }
        let movies = app.buttons["section-movies"]
        for _ in 0..<6 where !movies.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        let collections = app.buttons["Collections"]
        select(collections, in: app)
        XCTAssertTrue(collections.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertEqual(upToTheBar(app).identifier, "section-movies", "Up reached another tab")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["section-music"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(movies.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(collections.wait(for: \.isSelected, toEqual: true, timeout: 5), "Movies forgot its view")

        XCUIRemote.shared.press(.select)
        let titles = app.buttons.matching(
            NSPredicate(format: "label == 'Movies' AND NOT identifier BEGINSWITH 'section-'")
        )
        .firstMatch
        XCTAssertTrue(titles.wait(for: \.isSelected, toEqual: true, timeout: 5), "choosing Movies kept Collections")
    }

    /// Moving along the bar and back finds YouTube on the view it was left on, which only a section kept built
    /// remembers; choosing YouTube starts it over on Videos.
    func testYouTubeStaysBuiltAcrossTabsAndChoosingItStartsItOver() throws {
        let app = try home()
        defer { app.terminate() }
        let youTube = app.buttons["section-youTube"]
        for _ in 0..<8 where !youTube.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        let stations = app.buttons["Stations"]
        select(stations, in: app)
        XCTAssertTrue(stations.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertEqual(upToTheBar(app).identifier, "section-youTube", "Up reached another tab")
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(app.buttons["section-search"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(youTube.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(stations.wait(for: \.isSelected, toEqual: true, timeout: 5), "YouTube was made again")

        XCUIRemote.shared.press(.select)
        let videos = app.buttons.matching(
            NSPredicate(format: "label == 'Videos' AND NOT identifier BEGINSWITH 'section-'")
        )
        .firstMatch
        XCTAssertTrue(videos.wait(for: \.isSelected, toEqual: true, timeout: 5), "choosing YouTube kept Stations")
    }

    /// A video played over the shell and closed leaves each section built as it was: Movies, hidden behind
    /// Home, is still on Collections.
    func testPlayingAVideoKeepsTheSectionsBuilt() throws {
        let app = try home()
        defer { app.terminate() }
        let movies = app.buttons["section-movies"]
        for _ in 0..<6 where !movies.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        let collections = app.buttons["Collections"]
        select(collections, in: app)
        XCTAssertTrue(collections.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertEqual(upToTheBar(app).identifier, "section-movies", "Up reached another tab")
        let home = app.buttons["section-home"]
        for _ in 0..<6 where !home.hasFocus {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(home.wait(for: \.isSelected, toEqual: true, timeout: 5))

        select(app.buttons["Resume"].firstMatch, in: app)
        assertPlaybackStarted(in: app)
        // Back steps out of the controls, then closes the player, which covers the bar until then.
        for _ in 0..<4 where !(home.exists && home.isHittable) {
            XCUIRemote.shared.press(.menu)
            Thread.sleep(forTimeInterval: 2)
        }
        XCTAssertTrue(home.exists && home.isHittable, "the player did not close")

        XCTAssertEqual(upToTheBar(app).identifier, "section-home", "Up reached another tab")
        for _ in 0..<6 where !movies.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(movies.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(collections.wait(for: \.isSelected, toEqual: true, timeout: 5), "Movies was made again")
    }

    /// The tab Up reaches, pressed once a second until one has focus.
    private func upToTheBar(_ app: XCUIApplication) -> XCUIElement {
        let tab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'section-' AND hasFocus == true"))
            .firstMatch
        for _ in 0..<8 where !tab.exists {
            XCUIRemote.shared.press(.up)
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(tab.exists, "Up never reached the bar from '\(focused(in: app).label)'")
        return tab
    }

    /// The demo profile's Home with focus on its tab, once the launch's splash has lifted and the hero,
    /// which the demo's playback history makes, has loaded.
    private func home() throws -> XCUIApplication {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        XCTAssertTrue(app.staticTexts["Also in progress"].waitForExistence(timeout: 20), "no hero")
        XCTAssertNotNil(settledScreenshot(app), "Home did not settle")
        return app
    }

    /// The sRGB color at a point of the 1920 × 1080-point screen, once the page has settled, is the ground's,
    /// give or take the rounding of a color conversion.
    private func assertGround(_ left: CGFloat, _ top: CGFloat, of app: XCUIApplication, _ message: String) throws {
        let shot = try XCTUnwrap(settledScreenshot(app), "the page did not settle")
        let image = try XCTUnwrap(shot.image.cgImage)
        let scale = CGFloat(image.width) / 1920
        let point = try XCTUnwrap(image.cropping(to: CGRect(x: left * scale, y: top * scale, width: 1, height: 1)))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var rgba = [UInt8](repeating: 0, count: 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        XCTAssertTrue(drawn)
        let color = rgba.prefix(3).map(Int.init)
        let off = zip(color, ground).map { abs($0 - $1) }.max() ?? 0
        let hex = color.map { String(format: "%02X", $0) }.joined()
        if off > 3 { add(XCTAttachment(screenshot: shot)) }
        XCTAssertLessThanOrEqual(off, 3, "\(message): #\(hex) at (\(Int(left)), \(Int(top)))")
    }
}
