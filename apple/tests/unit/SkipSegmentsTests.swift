import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class SkipSegmentsTests: XCTestCase {
    /// An intro from 0:30 to 1:30 and credits from 41:00 to 43:20, in a file of 43:22.
    private let intro = MediaSegment(id: UID.n(1), kind: .intro, startMs: 30_000, endMs: 90_000, source: .audio)
    private let credits = MediaSegment(
        id: UID.n(2), kind: .credits, startMs: 2_460_000, endMs: 2_600_000, source: .chapter)
    private let duration: Int64 = 2_602_000

    private func skips(intro: SkipMode? = nil, credits: SkipMode? = nil) -> SegmentSkips {
        SegmentSkips([self.intro, self.credits], intro: intro, credits: credits)
    }

    func testTheSegmentAtAPositionRunsFromItsStartUpToItsEnd() {
        var skips = skips()
        XCTAssertNil(skips.at(29_999, durationMs: duration, together: false).show)
        XCTAssertEqual(skips.at(30_000, durationMs: duration, together: false).show, intro)
        XCTAssertEqual(skips.at(89_999, durationMs: duration, together: false).show, intro)
        XCTAssertNil(skips.at(90_000, durationMs: duration, together: false).show)
        XCTAssertEqual(skips.at(2_500_000, durationMs: duration, together: false).show, credits)
    }

    func testASegmentEndsAtTheFilesEndWhenThatComesFirst() {
        var skips = skips()
        XCTAssertEqual(skips.at(2_550_000, durationMs: 2_600_001, together: false).show, credits)
        XCTAssertNil(skips.at(2_550_000, durationMs: 2_550_000, together: false).show)
        XCTAssertEqual(skips.at(2_550_000, durationMs: nil, together: false).show, credits, "an unknown end")
    }

    func testButtonShowsTheControlAndNeverSkips() {
        var skips = skips(intro: .button)
        for ms: Int64 in [30_000, 31_000, 60_000] {
            let at = skips.at(ms, durationMs: duration, together: false)
            XCTAssertEqual(at.show, intro)
            XCTAssertNil(at.skip)
        }
    }

    func testAProfileThatNeverChoseGetsTheButton() {
        var skips = SegmentSkips([intro, credits], intro: nil, credits: nil)
        XCTAssertEqual(skips.at(40_000, durationMs: duration, together: false).show, intro)
        XCTAssertEqual(skips.at(2_500_000, durationMs: duration, together: false).show, credits)
    }

    func testOffShowsNothingForItsKindOnly() {
        var skips = skips(intro: .off, credits: .button)
        let inIntro = skips.at(40_000, durationMs: duration, together: false)
        XCTAssertNil(inIntro.show)
        XCTAssertNil(inIntro.skip)
        XCTAssertEqual(skips.at(2_500_000, durationMs: duration, together: false).show, credits)
    }

    func testAutoSkipsOncePerPlaybackThenShowsTheControl() {
        var skips = skips(intro: .auto)
        let first = skips.at(30_250, durationMs: duration, together: false)
        XCTAssertEqual(first.skip, intro)
        XCTAssertNil(first.show)
        let again = skips.at(30_500, durationMs: duration, together: false)
        XCTAssertNil(again.skip, "once per playback")
        XCTAssertEqual(again.show, intro)
    }

    func testAutoSkipsWhenPlayStartsInsideTheSegment() {
        var skips = skips(credits: .auto)
        XCTAssertEqual(skips.at(2_550_000, durationMs: duration, together: false).skip, credits)
    }

    func testAViewersSeekIntoASegmentShowsTheControlInsteadOfAutoSkipping() {
        var skips = skips(intro: .auto)
        skips.seeked(toMs: 45_000)
        let at = skips.at(45_000, durationMs: duration, together: false)
        XCTAssertNil(at.skip)
        XCTAssertEqual(at.show, intro)
    }

    func testASeekIntoOneSegmentLeavesTheOthersAuto() {
        var skips = skips(intro: .auto, credits: .auto)
        skips.seeked(toMs: 45_000)
        XCTAssertEqual(skips.at(2_470_000, durationMs: duration, together: false).skip, credits)
    }

    func testASeekOutsideEverySegmentLeavesAutoAsItWas() {
        var skips = skips(intro: .auto)
        skips.seeked(toMs: 10_000)
        XCTAssertEqual(skips.at(30_000, durationMs: duration, together: false).skip, intro)
    }

    func testWatchTogetherShowsTheControlWhereAutoWouldSkip() {
        var skips = skips(intro: .auto)
        let at = skips.at(30_000, durationMs: duration, together: true)
        XCTAssertNil(at.skip)
        XCTAssertEqual(at.show, intro)
        XCTAssertNil(
            skips.at(31_000, durationMs: duration, together: false).skip,
            "leaving the Watch together later does not skip a segment already shown")
    }

    func testAKindThisBuildDoesNotKnowShowsNothing() {
        let unknown = MediaSegment(id: UID.n(3), kind: .unknown("recap"), startMs: 0, endMs: 10_000, source: .audio)
        var skips = SegmentSkips([unknown], intro: .auto, credits: .auto)
        let at = skips.at(5_000, durationMs: duration, together: false)
        XCTAssertNil(at.show)
        XCTAssertNil(at.skip)
    }

    func testSkippingSeeksToTheSegmentsEnd() {
        XCTAssertEqual(intro.skipTarget(durationMs: duration, together: false), 90_000)
        XCTAssertEqual(intro.skipTarget(durationMs: duration, together: true), 90_000)
        let early = MediaSegment(
            id: UID.n(4), kind: .credits, startMs: 2_400_000, endMs: 2_500_000, source: .chapter)
        XCTAssertEqual(early.skipTarget(durationMs: duration, together: false), 2_500_000, "credits before a scene")
    }

    func testCreditsEndingWithinFiveSecondsOfTheEndSkipToTheEnd() {
        XCTAssertEqual(credits.skipTarget(durationMs: duration, together: false), duration)
        let atFive = MediaSegment(
            id: UID.n(5), kind: .credits, startMs: 2_400_000, endMs: duration - 5000, source: .chapter)
        XCTAssertEqual(atFive.skipTarget(durationMs: duration, together: false), duration)
        let pastFive = MediaSegment(
            id: UID.n(6), kind: .credits, startMs: 2_400_000, endMs: duration - 5001, source: .chapter)
        XCTAssertEqual(pastFive.skipTarget(durationMs: duration, together: false), duration - 5001)
        let introAtEnd = MediaSegment(
            id: UID.n(7), kind: .intro, startMs: 2_400_000, endMs: duration - 1000, source: .chapter)
        XCTAssertEqual(introAtEnd.skipTarget(durationMs: duration, together: false), duration - 1000)
        XCTAssertEqual(credits.skipTarget(durationMs: nil, together: false), 2_600_000, "an unknown end")
    }

    func testInWatchTogetherCreditsToTheEndLandOneSecondShort() {
        XCTAssertEqual(credits.skipTarget(durationMs: duration, together: true), duration - 1000)
    }

    func testEachKindHasItsControlsLabel() {
        XCTAssertEqual(intro.skipLabel, "Skip Intro")
        XCTAssertEqual(credits.skipLabel, "Skip Credits")
    }

    func testEachModeIsNamedAsTheSettingsListIt() {
        XCTAssertEqual(
            SkipMode.allCases.map { $0.label(for: .intro) }, ["Show Skip Intro", "Skip automatically", "Off"])
        XCTAssertEqual(
            SkipMode.allCases.map { $0.label(for: .credits) }, ["Show Skip Credits", "Skip automatically", "Off"])
    }
}

extension PlayerModelTests {
    /// File 1 of 43:22 with an intro from 0:30 to 1:30 and credits from 41:00 to 43:20, for profile 2 with
    /// `intro` and `credits` as its modes; nil leaves the replica without them.
    func serveSegments(intro: String? = nil, credits: String? = nil) throws {
        try serveFile { db in
            try db.account(2, "Robin")
            try db.execute(
                sql: "UPDATE account SET intro_skip = ?, credits_skip = ? WHERE id = ?",
                arguments: [intro, credits, UID.n(2)])
            for (number, kind, start, end) in [(30, "intro", 30_000, 90_000), (31, "credits", 2_460_000, 2_600_000)] {
                try db.execute(
                    sql: """
                        INSERT INTO media_segment(id, media_file_id, kind, start_ms, end_ms, source)
                        VALUES (?, ?, ?, ?, ?, 'audio')
                        """, arguments: [UID.n(number), UID.n(1), kind, start, end])
            }
            try db.execute(sql: "UPDATE media_file SET duration_ms = 2602000 WHERE id = ?", arguments: [UID.n(1)])
        }
        output.durationMs = 2_602_000
    }

    func play(at ms: Int64) {
        output.positionMs = ms
        model.checkSegment()
    }

    func testThePlayerShowsTheSkipControlOfTheSegmentAtThePlayheadAndSkipsPastIt() async throws {
        try serveSegments()
        await model.start()
        play(at: 10_000)
        XCTAssertNil(model.skipping.shown)
        play(at: 40_000)
        XCTAssertEqual(model.skipping.shown?.skipLabel, "Skip Intro", "a profile that never chose gets the button")
        XCTAssertEqual(output.seeks, [], "the button never skips by itself")
        model.skipSegment(together: nil)
        XCTAssertEqual(output.seeks, [90_000])
        XCTAssertNil(model.skipping.shown)
        play(at: 90_000)
        XCTAssertNil(model.skipping.shown)
    }

    func testCreditsRunningToTheEndSkipToTheEndSoUpNextFollows() async throws {
        try serveSegments(credits: "button")
        await model.start()
        play(at: 2_500_000)
        XCTAssertEqual(model.skipping.shown?.skipLabel, "Skip Credits")
        model.skipSegment(together: nil)
        XCTAssertEqual(output.seeks, [2_602_000])
    }

    /// A Cast receiver knows no duration until it reports status; the file's stands in, as on the web.
    func testCreditsToTheEndUseTheFilesDurationUntilTheOutputKnowsItsOwn() async throws {
        try serveSegments(credits: "button")
        output.durationMs = nil
        await model.start()
        play(at: 2_601_000)
        XCTAssertNil(model.skipping.shown, "past the credits' end")
        play(at: 2_500_000)
        model.skipSegment(together: nil)
        XCTAssertEqual(output.seeks, [2_602_000])
    }

    func testAutoSkipsOnceAndAViewersSeekBackIntoTheIntroShowsTheControl() async throws {
        try serveSegments(intro: "auto")
        await model.start()
        play(at: 30_200)
        XCTAssertEqual(output.seeks, [90_000])
        XCTAssertNil(model.skipping.shown)
        model.seek(toMs: 45_000, together: nil)
        model.checkSegment()
        XCTAssertEqual(output.seeks, [90_000, 45_000], "no second skip")
        XCTAssertEqual(model.skipping.shown?.skipLabel, "Skip Intro")
    }

    func testOffShowsNothing() async throws {
        try serveSegments(intro: "off", credits: "off")
        await model.start()
        play(at: 40_000)
        play(at: 2_500_000)
        XCTAssertNil(model.skipping.shown)
        XCTAssertEqual(output.seeks, [])
    }

    func testNothingShowsOrSkipsBeforeTheOutputReachesReady() async throws {
        try serveSegments(intro: "auto")
        output.hasStarted = false
        await model.start()
        play(at: 40_000)
        XCTAssertNil(model.skipping.shown)
        XCTAssertEqual(output.seeks, [])
        output.hasStarted = true
        model.checkSegment()
        XCTAssertEqual(output.seeks, [90_000], "play started in the intro")
    }

    func testThePlayheadIsCheckedOnTheOutputsBeatsSoAPausedPlayerChecksNothing() async throws {
        try serveSegments(intro: "auto")
        await model.start()
        output.positionMs = 30_200
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(output.seeks, [], "checked with no beat of the clock")
        output.clock.pulse()
        try await until { self.output.seeks == [90_000] }
    }

    func testAFileWithNoSegmentsWatchesNoPlayhead() async throws {
        try serveFile { _ in }
        await model.start()
        XCTAssertNil(model.skipping.watch)
    }

    func testAPlayerThatEndsItsSessionShowsNoControl() async throws {
        try serveSegments()
        await model.start()
        play(at: 40_000)
        XCTAssertNotNil(model.skipping.shown)
        await model.stop()
        model.checkSegment()
        XCTAssertNil(model.skipping.shown)
    }
}

extension PlayerModelTests {
    func testARestartOfTheSameFileKeepsWhatThisPlaybackSkipped() async throws {
        try serveSegments(intro: "auto")
        transport.routes["PUT /playback/sessions/\(UID.n(7))/display"] =
            (.ok, Fixtures.update("restart", Fixtures.stream(url: "/api/v2/streams/k2/1/master.m3u8")))
        await model.start()
        play(at: 30_500)
        XCTAssertEqual(output.seeks, [90_000])
        play(at: 40_000)
        XCTAssertEqual(output.seeks, [90_000], "played back into the intro, as after a restart, it shows instead")
        capabilities.current.screen = ScreenFacts(width: 1920, height: 1080, refreshRate: 60, edrHeadroom: 1)
        await model.capabilitiesChanged(.display)
        XCTAssertEqual(output.loaded.count, 2)
        play(at: 41_000)
        XCTAssertEqual(output.seeks, [90_000], "no second skip")
        XCTAssertEqual(model.skipping.shown?.skipLabel, "Skip Intro")
    }

    /// A Cast receiver handed playback at 1:30 reads 0 while it loads, which is not play starting in the intro.
    func testAnOutputReadingZeroBeforeItReachesItsStartSkipsNothing() async throws {
        try serveSegments(intro: "auto")
        await model.start()
        play(at: 0)
        play(at: 0)
        XCTAssertEqual(output.seeks, [])
        XCTAssertNil(model.skipping.shown)
        play(at: 90_000)
        play(at: 30_000)
        XCTAssertEqual(output.seeks, [90_000], "once moved, play reaching the intro skips it")
    }
}
