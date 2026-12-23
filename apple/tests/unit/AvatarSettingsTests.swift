import XCTest

@testable import RabbitEarsKit

/// What an Account page's avatar card offers: the Use Gravatar switch, and the Monogram color picker.
final class AvatarSettingsTests: XCTestCase {
    private struct Case {
        let server: Bool
        let kind: String
        /// The adult's own switch; nil where the server sent none.
        let on: Bool?
        let offered: Bool
        let value: Bool
        let colors: Bool
    }

    private func profile(_ kind: String, useGravatar: Bool?) -> Account {
        let json = kind == "adult" ? Fixtures.adult : Fixtures.kid
        let extra = useGravatar.map { #","useGravatar":\#($0)"# } ?? ""
        return Fixtures.decode(
            json.replacingOccurrences(of: #""isAdmin":false"#, with: #""isAdmin":false"# + extra), as: Account.self)
    }

    func testTheSwitchAndThePickerFollowTheServerSettingTheSwitchAndTheKind() {
        let table = [
            Case(server: true, kind: "adult", on: true, offered: true, value: true, colors: false),
            Case(server: true, kind: "adult", on: nil, offered: true, value: true, colors: false),
            Case(server: true, kind: "adult", on: false, offered: true, value: false, colors: true),
            Case(server: false, kind: "adult", on: true, offered: false, value: false, colors: true),
            Case(server: false, kind: "adult", on: false, offered: false, value: false, colors: true),
            Case(server: true, kind: "kid", on: nil, offered: false, value: false, colors: true),
            Case(server: false, kind: "kid", on: nil, offered: false, value: false, colors: true),
        ]
        for row in table {
            let settings = AvatarSettings(profile: profile(row.kind, useGravatar: row.on), serverGravatar: row.server)
            let label = "server \(row.server), \(row.kind), switch \(String(describing: row.on))"
            XCTAssertEqual(settings.offersGravatar, row.offered, label)
            XCTAssertEqual(settings.usesGravatar, row.value, label)
            XCTAssertEqual(settings.showsColors, row.colors, label)
        }
    }
}
