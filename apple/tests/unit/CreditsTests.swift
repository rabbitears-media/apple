import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// Credits: the server's sources, and the open-source list each app bundles.
@MainActor
final class CreditsTests: XCTestCase {
    private let sources = #"""
        {"sources":[
          {"name":"Gravatar","url":"https://gravatar.com","notice":"Profile pictures"},
          {"name":"TMDB","url":"https://www.themoviedb.org/about","notice":"This product uses the TMDB API."}
        ],"extensions":[]}
        """#

    func testASourceNamesItsHostWithoutWWW() {
        let tmdb = Components.Schemas.CreditSource(
            name: "TMDB", url: "https://www.themoviedb.org/about", notice: "n")
        XCTAssertEqual(tmdb.host, "themoviedb.org")
        XCTAssertEqual(
            Components.Schemas.CreditSource(name: "G", url: "https://gravatar.com", notice: "n").host, "gravatar.com")
    }

    func testTheListDecodesAsTheBuildWroteIt() throws {
        let data = Data(
            #"[{"name":"GRDB.swift","version":"v7.12.0","license":"MIT","text":"MIT License"}]"#.utf8)
        XCTAssertEqual(
            try OpenSourceList.decode(data),
            [OpenSourcePackage(name: "GRDB.swift", version: "v7.12.0", license: "MIT", text: "MIT License")])
        XCTAssertThrowsError(try OpenSourceList.decode(Data(#"[{"name":"x"}]"#.utf8)))
    }

    func testLoadingShowsTheServersSourcesAndOpeningAPackageShowsItsLicenseUntilBack() async throws {
        let app = try SyncedApp { _ in }
        defer { app.remove() }
        app.routes.routes["GET /credits"] = (.ok, sources)
        _ = try await app.synced()
        let packages = [
            OpenSourcePackage(name: "GRDB.swift", version: "v7.12.0", license: "MIT", text: "MIT License"),
            OpenSourcePackage(name: "lucide", version: "1.95.0", license: "ISC", text: "ISC License"),
        ]
        let credits = CreditsModel(app: app.model, packages: packages)
        XCTAssertEqual(credits.sources, [])
        await credits.load()
        XCTAssertEqual(credits.sources.map(\.name), ["Gravatar", "TMDB"])
        XCTAssertNil(credits.error)
        XCTAssertEqual(credits.packages.map(\.name), ["GRDB.swift", "lucide"])
        XCTAssertNil(credits.opened)
        credits.open(packages[1])
        XCTAssertEqual(credits.opened?.text, "ISC License")
        credits.back()
        XCTAssertNil(credits.opened)
    }

    func testASourcesFailureLeavesTheLicensesReadable() async throws {
        let app = try SyncedApp { _ in }
        defer { app.remove() }
        app.routes.routes["GET /credits"] = (.internalServerError, Fixtures.error("internal"))
        _ = try await app.synced()
        let credits = CreditsModel(
            app: app.model, packages: [OpenSourcePackage(name: "a", version: "1", license: "MIT", text: "t")])
        await credits.load()
        XCTAssertEqual(credits.sources, [])
        XCTAssertNotNil(credits.error)
        XCTAssertEqual(credits.packages.count, 1)
    }
}
