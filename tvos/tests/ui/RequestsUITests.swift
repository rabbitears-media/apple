import XCTest

/// Requests through the real remote: the profile menu offers it once the server has it on, My requests says
/// nothing is requested, and Browse's search field takes focus. Nothing here needs TMDB to answer.
@MainActor
final class RequestsUITests: XCTestCase {
    func testRequestsOpensFromTheProfileMenuByRemoteAlone() async throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        try await turnRequestsOn(demo)
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        showProfiles(app, demo)
        select(app.buttons[demo.profile], in: app)
        XCTAssertTrue(app.buttons["section-home"].wait(for: \.hasFocus, toEqual: true, timeout: 30))
        select(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile: '")).firstMatch, in: app)
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let requests = app.buttons["Requests"].firstMatch
        XCTAssertTrue(requests.waitForExistence(timeout: 10), "the profile menu does not offer Requests")
        select(requests, in: app)

        let mine = app.buttons["My requests"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "Requests did not open")
        XCTAssertTrue(app.buttons["Browse"].exists)
        let search = app.textFields["requests-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        focus(search, in: app)
        XCTAssertTrue(search.hasFocus, "Down from the views did not reach the search field")

        select(mine, in: app)
        XCTAssertTrue(
            app.staticTexts["You have not requested anything yet."].waitForExistence(timeout: 20),
            "My requests did not say it is empty")

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(mine.waitForNonExistence(timeout: 10), "Back did not leave Requests")
    }

    /// Requests is off until an admin saves a TMDB key and turns it on. The server only checks a key it can
    /// reach TMDB with; a fake one is stored unchecked while TMDB is unreachable.
    private func turnRequestsOn(_ demo: DemoConfiguration) async throws {
        func call(_ path: String, _ body: [String: Any], method: String, token: String? = nil) async throws -> Data {
            var request = URLRequest(url: try XCTUnwrap(URL(string: demo.server + "/api/v2" + path)))
            request.httpMethod = method
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            XCTAssertTrue(
                (200..<300).contains(status),
                "\(method) \(path): \(status) \(String(data: data, encoding: .utf8) ?? "")")
            return data
        }
        let signedIn = try await call(
            "/auth/sign-in",
            ["email": demo.email, "password": demo.password, "deviceName": "Requests UI test", "platform": "web"],
            method: "POST")
        let token = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: signedIn) as? [String: Any])?["token"] as? String)
        _ = try await call(
            "/settings",
            ["serverName": "The Living Room", "tmdbKey": "replace-me", "requestsEnabled": true], method: "PUT",
            token: token)
    }
}
