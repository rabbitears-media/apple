import XCTest

@testable import RabbitEarsKit

/// The changelog each app bundles: its shape, its order, and its dates as calendar days.
final class ChangelogTests: XCTestCase {
    private let usEnglish = Locale(identifier: "en_US")

    func testAnEmptyFileHasNoEntries() throws {
        XCTAssertEqual(try Changelog.decode(Data("[]".utf8)), [])
    }

    func testEntriesKeepTheFilesOrderAndSentences() throws {
        let entries = try Changelog.decode(
            Data(
                """
                [
                  {"date": "2026-12-05", "changes": ["Splash.", "What’s new."]},
                  {"date": "2026-11-28", "changes": ["Offers."]}
                ]
                """.utf8))
        XCTAssertEqual(entries.map { $0.dateText(locale: usEnglish) }, ["December 5, 2026", "November 28, 2026"])
        XCTAssertEqual(entries.map(\.changes), [["Splash.", "What’s new."], ["Offers."]])
    }

    func testAMalformedFileIsAnError() {
        for json in [
            "",
            "{}",
            #"[{"changes": ["No date."]}]"#,
            #"[{"date": "2026-12-05"}]"#,
            #"[{"date": "2026-12-05", "changes": []}]"#,
            #"[{"date": "2026-12-05", "changes": [""]}]"#,
            #"[{"date": "2026-12-5", "changes": ["Short day."]}]"#,
            #"[{"date": "2026-02-30", "changes": ["No such day."]}]"#,
            #"[{"date": "2026-12-05T00:00:00Z", "changes": ["A time."]}]"#,
            #"[{"date": "2026-11-28", "changes": ["Older."]}, {"date": "2026-12-05", "changes": ["Newer."]}]"#,
        ] {
            XCTAssertThrowsError(try Changelog.decode(Data(json.utf8)), json)
        }
    }

    func testADateIsTheSameDayInEveryTimeZone() throws {
        let entry = try XCTUnwrap(
            Changelog.decode(Data(#"[{"date": "2026-12-05", "changes": ["Splash."]}]"#.utf8)).first)
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for zone in ["Pacific/Kiritimati", "Pacific/Pago_Pago", "America/New_York", "UTC"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            XCTAssertEqual(entry.dateText(locale: usEnglish), "December 5, 2026", zone)
        }
    }

    func testTheBundledFileDecodes() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: Changelog.resource, withExtension: "json"),
            "\(Changelog.resource).json is bundled")
        let entries = try Changelog.decode(Data(contentsOf: url))
        for problem in limitProblems(entries) {
            XCTFail("\(Changelog.resource).json: \(problem)")
        }
    }

    func testADayHoldsAtMostTwelveChangesOfAtMostEightyCharacters() throws {
        let longest = String(repeating: "a", count: 80)
        XCTAssertEqual(limitProblems(try decode(Array(repeating: longest, count: 12))), [])
        XCTAssertEqual(
            limitProblems(try decode([longest + "a"])),
            ["2026-12-05 has a change over 80 characters: \(longest)a"])
        XCTAssertEqual(
            limitProblems(try decode(Array(repeating: "a", count: 13))),
            ["2026-12-05 has 13 changes, more than 12"])
    }

    private func decode(_ changes: [String]) throws -> [ChangelogEntry] {
        try Changelog.decode(JSONEncoder().encode([Day(date: "2026-12-05", changes: changes)]))
    }

    private struct Day: Encodable {
        let date: String
        let changes: [String]
    }

    private func limitProblems(_ entries: [ChangelogEntry]) -> [String] {
        entries.flatMap { entry in
            let date = entry.date.formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
            return (entry.changes.count > 12 ? ["\(date) has \(entry.changes.count) changes, more than 12"] : [])
                + entry.changes.filter { $0.count > 80 }.map { "\(date) has a change over 80 characters: \($0)" }
        }
    }
}
