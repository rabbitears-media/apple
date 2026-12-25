import Foundation
import XCTest

@testable import RabbitEarsKit

final class PossessiveTests: XCTestCase {
    /// Scalar for scalar: String equality would pass a name changed to a canonically equivalent one.
    func testTheServersSharedCasesFormAsTheServerDoes() throws {
        let fixture = try JSONDecoder().decode(PossessiveFixture.self, from: Data(PossessiveCases.json.utf8))
        XCTAssertFalse(fixture.cases.isEmpty)
        for given in fixture.cases {
            let formed = Format.possessive(given.name)
            XCTAssertEqual(
                Array(formed.unicodeScalars), Array(given.possessive.unicodeScalars), "\(given.case): \(formed)")
        }
    }
}

/// The shape of the server's fixtures/possessive.json.
private struct PossessiveFixture: Decodable {
    struct Case: Decodable {
        let `case`: String
        let name: String
        let possessive: String
    }
    let cases: [Case]
}
