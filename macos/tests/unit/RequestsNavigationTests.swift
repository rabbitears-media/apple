import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

@MainActor
final class RequestsNavigationTests: XCTestCase {
    func testRequestsPagesOpenAndAreLeftTogether() {
        let browser = Browser()
        let key = RequestKey(RequestKey.Kind.movie, 603)
        browser.open(.album(.n(5)))
        browser.openRequests()
        browser.openRequests()
        browser.open(RequestTarget.page(key))
        browser.open(RequestTarget.library(.n(7)))
        XCTAssertEqual(browser.path, [.album(.n(5)), .requests, .requestTitle(key), .item(.n(7))])
        browser.leaveRequests()
        XCTAssertEqual(browser.path, [.album(.n(5))], "back to where Requests was entered")
    }
}
