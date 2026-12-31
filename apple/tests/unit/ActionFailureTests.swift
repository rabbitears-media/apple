import Foundation
import XCTest

@testable import RabbitEarsKit

@MainActor
final class ActionFailureTests: XCTestCase {
    func testAFailedActionSaysWhyAndA401MeansSignedOut() {
        XCTAssertEqual(
            AppError.text(APIError(status: 401, code: .unauthorized, message: "Email or password is wrong.")),
            "Signed out.")
        XCTAssertEqual(AppError.text(APIError(status: 409, code: .conflict, message: "Taken.")), "Taken.")
        XCTAssertEqual(AppError.text(AppError.pinRequired), "This profile needs its PIN.")
    }

    func testRunningAnActionIsNilOnceItSucceedsElseItsFailure() async {
        let succeeded = await AppError.text {}
        XCTAssertNil(succeeded)
        let failed = await AppError.text {
            throw APIError(status: 401, code: .unauthorized, message: "Email or password is wrong.")
        }
        XCTAssertEqual(failed, "Signed out.")
    }
}
