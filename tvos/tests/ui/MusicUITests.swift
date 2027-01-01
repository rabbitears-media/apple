import XCTest

/// The Now Playing chip and the music player's controls, through the real remote.
@MainActor
final class MusicUITests: XCTestCase {
    func testTheChipShowsOnEveryScreenClearOfThePageUnderIt() throws {
        let app = try playingFirstLight()
        defer { app.terminate() }
        let chip = nowPlayingChip(app)
        // The album's 440-point art sits 28 points above its title.
        let title = app.staticTexts["First Light"].firstMatch
        XCTAssertLessThanOrEqual(chip.frame.maxY, title.frame.minY - 468 + 2, "the chip covers the album's art")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["section-music"].waitForExistence(timeout: 10))
        select(app.buttons["section-home"], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no chip on Home")
        XCTAssertEqual(chip.frame.midY, app.buttons["section-home"].frame.midY, accuracy: 10, "not level with the bar")

        select(app.buttons["section-movies"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Aurora'")).firstMatch, in: app)
        let movie = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Aurora'")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 15), "not on Aurora")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no chip on a movie")
        // The title is level with the poster's top.
        XCTAssertLessThanOrEqual(chip.frame.maxY, movie.frame.minY, "the chip covers the movie's page")
    }

    func testTheTrackButtonsChangeTrackWhileLeftAndRightOnlyMoveFocus() throws {
        let app = try playingFirstLight()
        defer { app.terminate() }
        select(nowPlayingChip(app), in: app)
        let next = app.buttons["Next"]
        let previous = app.buttons["Previous"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "no Next button")
        XCTAssertTrue(previous.exists, "no Previous button")
        XCTAssertFalse(app.staticTexts["Click left or right to change track"].exists)
        let first = app.staticTexts["Opening"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "not playing the album's first song")

        XCUIRemote.shared.press(.right)
        Thread.sleep(forTimeInterval: 2)
        XCUIRemote.shared.press(.left)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(first.exists, "left or right changed the track")

        // Down to the controls, then along them to their first button.
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        for _ in 0..<8 where !previous.hasFocus {
            XCUIRemote.shared.press(.left)
            Thread.sleep(forTimeInterval: 1)
        }
        assertLitWhite(previous, "Previous")
        XCUIRemote.shared.press(.right)
        assertLitWhite(next, "Next")
        XCTAssertTrue(first.exists, "moving along the controls changed the track")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(first.wait(for: \.exists, toEqual: false, timeout: 10), "Next did not change the track")
        XCTAssertTrue(next.hasFocus, "changing track took focus off Next")

        let airPlay = app.buttons["AirPlay"]
        for _ in 0..<8 where !airPlay.hasFocus {
            XCUIRemote.shared.press(.right)
            Thread.sleep(forTimeInterval: 1)
        }
        assertLitWhite(airPlay, "AirPlay")
    }

    /// With the music playing, Play/Pause on a movie's focused Play plays the movie as Select does, and in the
    /// player pauses it.
    func testPlayPauseOnAFocusedPlayPlaysOverTheMusicAndPausesTheVideo() throws {
        let app = try playingFirstLight()
        defer { app.terminate() }
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(app.buttons["section-music"].waitForExistence(timeout: 10))
        select(app.buttons["section-movies"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Aurora'")).firstMatch, in: app)
        let play = app.buttons.matching(NSPredicate(format: "label IN {'Play', 'Resume'}")).firstMatch
        XCTAssertTrue(play.wait(for: \.hasFocus, toEqual: true, timeout: 15), "the movie did not open on Play")
        XCUIRemote.shared.press(.playPause)
        assertPlaybackStarted(in: app)

        XCUIRemote.shared.press(.playPause)
        Thread.sleep(forTimeInterval: 2)
        let seek = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Seek'")).firstMatch
        if !seek.exists { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        let paused = seek.value as? String
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(seek.value as? String, paused, "Play/Pause did not pause the video")
    }

    /// A song chosen in Search plays alone: "in" finds Opening and Second Wind, and Opening ends without Second Wind
    /// following it.
    func testASongChosenInSearchPlaysAlone() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        select(app.buttons["section-search"], in: app)
        enter("in", into: app.textFields.firstMatch, in: app)
        let song = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Opening' AND NOT label BEGINSWITH 'Now playing'")
        ).firstMatch
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Second Wind'")).firstMatch
                .waitForExistence(timeout: 15), "the search did not find both songs")
        select(song, in: app)
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "the song did not play")
        XCTAssertTrue(chip.label.hasPrefix("Now playing: Opening"), "played \(chip.label)")
        // Each fixture song lasts 3 seconds. The chip leaves when the song ends, so this asks for another
        // song's chip instead of reading a label that can vanish between two calls.
        let another = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Now playing:' AND NOT label BEGINSWITH 'Now playing: Opening'")
        ).firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            XCTAssertFalse(another.exists, "went on to another song")
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    private func nowPlayingChip(_ app: XCUIApplication) -> XCUIElement {
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "no Now Playing chip")
        return chip
    }

    /// The app's focus look, a white fill, shows beside the button's icon, clear of the glyph however it scales.
    private func assertLitWhite(_ button: XCUIElement, _ name: String) {
        XCTAssertTrue(button.wait(for: \.hasFocus, toEqual: true, timeout: 5), "\(name) never took focus")
        Thread.sleep(forTimeInterval: 0.5)
        let shot = button.screenshot()
        var rgba = [UInt8](repeating: 0, count: 4)
        if let image = shot.image.cgImage,
            let pixel = image.cropping(to: CGRect(x: image.width / 10, y: image.height / 2, width: 1, height: 1))
        {
            rgba.withUnsafeMutableBytes { bytes in
                CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        let brightness = Double(rgba.prefix(3).map(Int.init).reduce(0, +)) / (3 * 255)
        if brightness <= 0.85 { add(XCTAttachment(screenshot: shot)) }
        XCTAssertGreaterThan(brightness, 0.85, "\(name) under focus is not lit white")
    }

    /// The demo profile playing the fixtures' album from its page, opened from the Music tab, on Repeat one: each
    /// of its songs lasts 3 seconds, which would otherwise end the queue mid-test.
    private func playingFirstLight() throws -> XCUIApplication {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        select(app.buttons["section-music"], in: app)
        select(app.buttons.matching(NSPredicate(format: "label CONTAINS 'First Light'")).firstMatch, in: app)
        // Paused before the album's last song ends, so the player stays open while Repeat is reached; started again
        // if a slow run lets the album end first.
        let next = app.buttons["Next"]
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now playing:'")).firstMatch
        for _ in 0..<3 where !next.exists {
            select(app.buttons["Play"], in: app)
            guard chip.waitForExistence(timeout: 20) else { continue }
            select(chip, in: app)
            if next.waitForExistence(timeout: 5) { XCUIRemote.shared.press(.playPause) }
        }
        XCTAssertTrue(next.exists, "the player did not open")
        XCUIRemote.shared.press(.down)
        Thread.sleep(forTimeInterval: 1)
        let repeating = app.buttons["Repeat"]
        select(repeating, in: app)
        select(repeating, in: app)
        XCTAssertTrue(app.buttons["Repeat one"].waitForExistence(timeout: 5), "Repeat did not reach Repeat one")
        XCUIRemote.shared.press(.menu)
        // The album from its first song again, which now plays on.
        select(app.buttons["Play"], in: app)
        return app
    }
}
