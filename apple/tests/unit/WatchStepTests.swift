import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class WatchStepTests: XCTestCase {
    private func catalog(
        _ items: [String], watch: [String] = [], members: [UID: [UID]] = [:], editions: TitleEditions = .init()
    ) -> Catalog {
        Catalog(
            items: items.map { Fixtures.decode($0, as: Item.self) },
            watch: watch.map { Fixtures.decode($0, as: Components.Schemas.WatchState.self) }, members: members,
            editions: editions)
    }

    /// Show 10 over seasons 11 and 12; episodes 101, 102 in 11 and 201 in 12; movie 20, which TMDB says
    /// runs 100 minutes, its default edition 2001 of 50 and edition 2002 of 120; episodes 101 and 102
    /// in editions of 50 minutes, 201 in none.
    private func sample(watch: [String] = [], members: [UID: [UID]] = [:]) -> Catalog {
        catalog(
            [
                Fixtures.item(10, "show", "Show"),
                Fixtures.item(11, "season", "S1", parent: 10, season: 1),
                Fixtures.item(12, "season", "S2", parent: 10, season: 2),
                Fixtures.item(101, "episode", "A", parent: 11, season: 1, episode: 1, runtime: 50),
                Fixtures.item(102, "episode", "B", parent: 11, season: 1, episode: 2, runtime: 50),
                Fixtures.item(201, "episode", "C", parent: 12, season: 2, episode: 1),
                Fixtures.item(20, "movie", "Movie", runtime: 100),
                Fixtures.item(13, "season", "Empty", parent: 10, season: 3),
            ], watch: watch, members: members,
            editions: TitleEditions(
                runtimes: [2001: 3_000_000, 2002: 7_200_000, 1011: 3_000_000, 1021: 3_000_000],
                defaults: [20: 2001, 101: 1011, 102: 1021]))
    }

    private func title(_ watched: Bool = false, _ position: Int64, of duration: Int64?) -> Int {
        WatchStep.title(watched: watched, positionMs: position, durationMs: duration).percent
    }

    private func container(_ watched: Int, of total: Int, started: Bool = false) -> Int {
        WatchStep.container(total: total, watched: watched, started: started).percent
    }

    private struct TitleCase {
        let watched: Bool
        let position: Int64
        let duration: Int64?
        let step: Int

        init(_ watched: Bool, _ position: Int64, _ duration: Int64?, _ step: Int) {
            (self.watched, self.position, self.duration, self.step) = (watched, position, duration, step)
        }
    }

    private struct ContainerCase {
        let watched: Int
        let total: Int
        let started: Bool
        let step: Int

        init(_ watched: Int, _ total: Int, _ started: Bool, _ step: Int) {
            (self.watched, self.total, self.started, self.step) = (watched, total, started, step)
        }
    }

    func testATitleStepsByItsPositionRoundedUpToFivePercent() {
        let cases: [TitleCase] = [
            TitleCase(false, 0, 100_000, 0),
            TitleCase(true, 0, 100_000, 100),
            TitleCase(true, 50_000, 100_000, 100),
            TitleCase(false, 1, 6_000_000, 5),
            TitleCase(false, 86, 100, 90),
            TitleCase(false, 85, 100, 85),
            TitleCase(false, 50, 100, 50),
            TitleCase(false, 951, 1000, 95),
            TitleCase(false, 999, 1000, 95),
            TitleCase(false, 1000, 1000, 95),
            TitleCase(false, 5000, 1000, 95),
            TitleCase(false, 30_000, nil, 5),
            TitleCase(false, 30_000, 0, 5),
            TitleCase(false, 0, nil, 0),
        ]
        for given in cases {
            XCTAssertEqual(title(given.watched, given.position, of: given.duration), given.step, "\(given)")
        }
    }

    func testAContainerStepsByItsWatchedShareRoundedUpToFivePercent() {
        let cases: [ContainerCase] = [
            ContainerCase(0, 0, false, 100),
            ContainerCase(0, 0, true, 100),
            ContainerCase(-1, 0, true, 100),
            ContainerCase(-2, 4, true, 5),
            ContainerCase(-2, 4, false, 0),
            ContainerCase(3, 3, false, 100),
            ContainerCase(3, 3, true, 100),
            ContainerCase(0, 3, false, 0),
            ContainerCase(0, 3, true, 5),
            ContainerCase(1, 21, false, 5),
            ContainerCase(1, 20, false, 5),
            ContainerCase(2, 20, false, 10),
            ContainerCase(10, 20, false, 50),
            ContainerCase(19, 20, false, 95),
            ContainerCase(20, 21, false, 95),
            ContainerCase(39, 40, false, 95),
            ContainerCase(1, 3, false, 35),
            ContainerCase(2, 3, true, 70),
        ]
        for given in cases {
            XCTAssertEqual(container(given.watched, of: given.total, started: given.started), given.step, "\(given)")
        }
    }

    func testTheServersSharedCasesStepAsTheServerDoes() throws {
        let cases = try JSONDecoder().decode(WatchStepFixture.self, from: Data(WatchStepCases.json.utf8))
        XCTAssertFalse(cases.titles.isEmpty)
        XCTAssertFalse(cases.containers.isEmpty)
        for given in cases.titles {
            XCTAssertEqual(title(given.watched, given.positionMs, of: given.durationMs), given.step, given.name)
        }
        for given in cases.containers {
            XCTAssertEqual(
                container(given.watched, of: given.total, started: given.started), given.step, given.name)
        }
    }

    func testEveryStepHasItsOwnMark() {
        let started = stride(from: 5, through: 95, by: 5).map {
            WatchStep.title(watched: false, positionMs: Int64($0), durationMs: 100).icon
        }
        let marks = [WatchStep.unwatched.icon] + started + [WatchStep.watched.icon]
        XCTAssertEqual(Set(marks).count, 21)
        XCTAssertEqual(WatchStep.unwatched.icon, .circleFilled)
        XCTAssertEqual(WatchStep.watched.icon, .circle)
        XCTAssertEqual(Set(WatchStep.pies).count, 19)
        XCTAssertEqual(
            WatchStep.title(watched: false, positionMs: 40, durationMs: 100).icon.rawValue, "lucide-circle-pie-40")
        XCTAssertEqual(
            WatchStep.title(watched: false, positionMs: 1, durationMs: 100).icon.rawValue, "lucide-circle-pie-5")
        XCTAssertEqual(
            WatchStep.title(watched: false, positionMs: 95, durationMs: 100).icon.rawValue, "lucide-circle-pie-95")
    }

    func testTheMarkSaysHowMuchIsWatchedAndTheToggleWhatItDoes() {
        let started = WatchStep.title(watched: false, positionMs: 86, durationMs: 100)
        XCTAssertEqual([WatchStep.unwatched, started, .watched].map(\.dotIcon), [.circleFilled, .circlePie90, nil])
        XCTAssertEqual([WatchStep.unwatched, started, .watched].map(\.dotLabel), ["Unwatched", "90% watched", nil])
        XCTAssertEqual(
            [WatchStep.unwatched, started, .watched].map(\.buttonLabel),
            ["Mark as Watched", "Mark as Watched", "Mark as Unwatched"])
        XCTAssertEqual([WatchStep.unwatched, started, .watched].map(\.toggled), [true, true, false])
        XCTAssertEqual([WatchStep.unwatched, started, .watched].map(\.tinted), [true, true, false])
    }

    func testATitleStepsByItsEditionsRuntimeAsTheServerDoesNotByTMDBs() {
        XCTAssertEqual(sample().watchStep(20), .unwatched)
        XCTAssertEqual(
            sample(watch: [Fixtures.watch(20, position: 1_500_000)]).watchStep(20).percent, 50,
            "25 minutes of the default edition's 50, not of TMDB's 100")
        XCTAssertEqual(
            sample(watch: [Fixtures.watch(20, position: 1_500_000, edition: 2002)]).watchStep(20).percent, 25,
            "of the 120 minutes of the edition the watch state names")
        XCTAssertEqual(
            sample(watch: [Fixtures.watch(20, position: 1_500_000, edition: 2003)]).watchStep(20).percent, 5,
            "an edition the replica lacks has no runtime, and is not the default's")
        XCTAssertEqual(sample(watch: [Fixtures.watch(20, watched: true)]).watchStep(20), .watched)
        XCTAssertEqual(sample(watch: [Fixtures.watch(20, position: 5, watched: true)]).watchStep(20), .watched)
        XCTAssertEqual(sample(watch: [Fixtures.watch(201, position: 600_000)]).watchStep(201).percent, 5)
    }

    func testAShowOrSeasonStepsByItsEpisodes() {
        XCTAssertEqual(sample().watchStep(10), .unwatched)
        let started = sample(watch: [Fixtures.watch(201, position: 5)])
        XCTAssertEqual(started.watchStep(12).percent, 5)
        XCTAssertEqual(started.watchStep(10).percent, 5)
        XCTAssertEqual(started.watchStep(11), .unwatched)
        let one = sample(watch: [Fixtures.watch(101, watched: true)])
        XCTAssertEqual(one.watchStep(11).percent, 50)
        XCTAssertEqual(one.watchStep(10).percent, 35)
        let all = sample(watch: [101, 102, 201].map { Fixtures.watch($0, watched: true) })
        XCTAssertEqual(all.watchStep(10), .watched)
        XCTAssertEqual(sample().watchStep(13), .watched, "a season with no episodes")
    }

    func testCollectionsChannelsAndPlaylistsStepByTheirTitles() {
        let catalog = sample(
            watch: [Fixtures.watch(20, watched: true), Fixtures.watch(21, position: 5)],
            members: [UID.n(30): [UID.n(20), UID.n(22), UID.n(23)], UID.n(31): [UID.n(21), UID.n(22)], UID.n(32): []])
        XCTAssertEqual(catalog.watchStep(ofTitles: [UID.n(20)]), .watched)
        XCTAssertEqual(catalog.watchStep(ofTitles: [UID.n(20), UID.n(22)]).percent, 50)
        XCTAssertEqual(catalog.watchStep(ofTitles: [UID.n(21), UID.n(22)]).percent, 5)
        XCTAssertEqual(catalog.watchStep(ofTitles: [UID.n(22), UID.n(23)]), .unwatched)
        XCTAssertEqual(catalog.watchStep(channel: UID.n(30)).percent, 35)
        XCTAssertEqual(catalog.watchStep(channel: UID.n(31)).percent, 5, "a video in progress starts its channel")
        XCTAssertEqual(catalog.watchStep(channel: UID.n(32)), .watched)
        XCTAssertEqual(catalog.watchStep(channel: UID.n(33)), .watched, "one with no videos the profile may see")
    }

    func testAMusicPlaylistHasNoStep() {
        let catalog = sample(members: [UID.n(40): [UID.n(20)]])
        XCTAssertNil(catalog.watchStep(playlist(40, .music)))
        XCTAssertEqual(catalog.watchStep(playlist(40, .movies)), .unwatched)
        XCTAssertEqual(catalog.watchStep(playlist(41, .youtube)), .watched)
    }

    func testAVideoStepsByItsOwnPositionAndLength() {
        XCTAssertEqual(video(position: 0).watchStep, .unwatched)
        XCTAssertEqual(video(position: 43_000, duration: 100_000).watchStep.percent, 45)
        XCTAssertEqual(video(position: 43_000, duration: nil).watchStep.percent, 5)
        XCTAssertEqual(video(position: 43_000, duration: 100_000, watched: true).watchStep, .watched)
    }

    private func playlist(_ id: Int, _ kind: PlaylistKind) -> Playlist {
        Playlist(
            id: UID.n(id), profileId: UID.n(1), name: "List", access: .owner, kind: kind, itemCount: 1,
            unwatchedCount: kind == .music ? nil : 1, durationMs: 0, createdAt: .now, modifiedAt: .now)
    }

    private func video(position: Int64, duration: Int64? = nil, watched: Bool = false) -> YouTubeVideo {
        YouTubeVideo(
            id: UID.n(50), libraryId: UID.n(4), channelId: UID.n(51), channelTitle: "Channel", title: "Video",
            durationMs: duration, watched: watched, positionMs: position, addedAt: .now)
    }
}

/// The shape of the server's fixtures/watch-step.json.
private struct WatchStepFixture: Decodable {
    struct Title: Decodable {
        let name: String
        let watched: Bool
        let positionMs: Int64
        let durationMs: Int64?
        let step: Int
    }
    struct Container: Decodable {
        let name: String
        let total: Int
        let watched: Int
        let started: Bool
        let step: Int
    }
    let titles: [Title]
    let containers: [Container]
}
