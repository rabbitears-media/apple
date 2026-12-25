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

    func testAHouseholdIsNamedByItsOwnNameElseItsOwnersPossessive() {
        XCTAssertEqual(Format.household("The Helgas", owner: "Chris"), "The Helgas")
        XCTAssertEqual(Format.household("Avery", owner: "Chris"), "Avery")
        XCTAssertEqual(Format.household(nil, owner: "Chris"), "Chris’ household")
        XCTAssertEqual(Format.household(nil, owner: "Ada"), "Ada’s household")
        XCTAssertEqual(Format.household(nil, owner: nil), "your household")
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
