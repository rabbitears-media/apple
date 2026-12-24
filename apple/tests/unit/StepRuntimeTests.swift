import GRDB
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

/// A title's watch step is a share of the runtime the server steps it by, read from the replica's
/// editions and files, so every client draws the same wedge.
@MainActor
final class StepRuntimeTests: XCTestCase {
    private var fixture: ReplicaFixture!

    override func setUp() { fixture = ReplicaFixture() }
    override func tearDown() { fixture.remove() }

    /// Avery (1); Dune (20), which TMDB says runs 100 minutes, in a default edition of no runtime whose
    /// larger file runs 40 and smaller 90, and a tagged cut of 120; Arrival (21) in no edition.
    private func catalog(_ watch: @escaping (Database) throws -> Void) async throws -> Catalog {
        let replica = try fixture.v1 { db in
            try db.account(1, "Avery")
            try db.item(20, "movie", "Dune", runtime: 100)
            try db.item(21, "movie", "Arrival", runtime: 100)
            try db.edition(201, of: 20)
            try db.file(2011, in: 201, size: 9000, durationMs: 2_400_000)
            try db.file(2012, in: 201, size: 10, durationMs: 5_400_000)
            try db.edition(202, of: 20, tag: "Extended", runtimeMs: 7_200_000)
            try db.file(2021, in: 202)
            try watch(db)
        }
        let model = CatalogModel(
            client: ServerEndpoint.default.client(token: "t", transport: RoutingTransport()), replica: replica,
            profileId: 1)
        await model.load()
        return model.catalog
    }

    func testTheDefaultEditionsLargestFileStepsATitleWithNoEditionNamed() async throws {
        let catalog = try await catalog { db in
            try db.watch(20, for: 1, position: 1_200_000)
            try db.watch(21, for: 1, position: 1_200_000)
        }
        XCTAssertEqual(catalog.watchStep(20).percent, 50, "20 of the largest file's 40 minutes, not TMDB's 100")
        XCTAssertEqual(catalog.watchStep(21).percent, 5, "a title in no edition has no runtime")
    }

    func testTheEditionTheWatchStateNamesStepsTheTitle() async throws {
        let catalog = try await catalog { db in try db.watch(20, for: 1, position: 1_800_000, edition: 202) }
        XCTAssertEqual(catalog.watchStep(20).percent, 25, "30 of the cut's 120 minutes, not of TMDB's 100")
    }
}
