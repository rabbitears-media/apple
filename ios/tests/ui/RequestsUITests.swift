import XCTest

/// Requests: the profile menu offers it only while the server has it on, and it needs no answer from TMDB to open
/// and say My requests is empty. The server's Requests setting is one the run keeps, so the test that turns it on
/// runs after the one that finds it off.
@MainActor
final class RequestsUITests: XCTestCase {
    func testProfileMenuHasNoRequestsWhileTheyAreOff() throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        let (_, tap) = home(app, demo)
        tap(app.buttons["Profile: \(demo.profile)"].firstMatch)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10), "the profile menu did not open")
        XCTAssertFalse(app.buttons["Requests"].exists, "Requests shows while the server has them off")
    }

    func testProfileMenuOffersRequestsOnceTheyAreOn() async throws {
        continueAfterFailure = false
        let demo = try DemoConfiguration()
        try await turnRequestsOn(demo)
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        let (_, tap) = home(app, demo)
        tap(app.buttons["Profile: \(demo.profile)"].firstMatch)
        let requests = app.buttons["Requests"].firstMatch
        XCTAssertTrue(requests.waitForExistence(timeout: 10), "the profile menu does not offer Requests")
        tap(requests)

        let mine = app.buttons["My requests"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "Requests did not open")
        XCTAssertTrue(app.buttons["Browse"].exists)
        XCTAssertTrue(app.textFields["Search Requests"].exists, "Browse has no search field")
        tap(mine)
        XCTAssertTrue(
            app.staticTexts["You have not requested anything yet."].waitForExistence(timeout: 20),
            "My requests did not say it is empty")
    }

    /// Requests are off until an admin saves a TMDB key and turns them on. The server checks a key only against a
    /// TMDB it can reach, which the demo server cannot, so a stand-in key is kept unchecked.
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
