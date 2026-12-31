import Foundation
import RabbitEarsAPI
import XCTest

@testable import RabbitEarsKit

final class PinEntryTests: XCTestCase {
    func testTakesFourDigitsAndIgnoresTheRest() {
        var entry = PinEntry()
        XCTAssertFalse(entry.type("1"))
        XCTAssertFalse(entry.type("x"))
        XCTAssertFalse(entry.type("2"))
        XCTAssertEqual(entry.accessibilityLabel, "PIN, 2 of 4 digits entered")
        XCTAssertFalse(entry.type("3"))
        XCTAssertTrue(entry.type("4"))
        XCTAssertFalse(entry.type("5"))
        XCTAssertEqual(entry.digits, "1234")
        entry.deleteBackward()
        XCTAssertEqual(entry.digits, "123")
    }
}

final class NewPinTests: XCTestCase {
    func testAPinIsFourDigitsConfirmedAndAMismatchSaysSoOnceTyped() {
        XCTAssertTrue(NewPin("0429", confirmation: "0429").isValid)
        XCTAssertNil(NewPin("0429", confirmation: "0429").confirmationError)
        XCTAssertNil(NewPin("0429", confirmation: "").confirmationError)
        XCTAssertFalse(NewPin("0429", confirmation: "").isValid)
        let mismatched = NewPin("0429", confirmation: "0428")
        XCTAssertEqual(mismatched.confirmationError, "PINs don’t match.")
        XCTAssertFalse(mismatched.isValid)
        for pin in ["042", "04291", "04a9", "０４２９"] {
            XCTAssertFalse(NewPin(pin, confirmation: pin).isValid, pin)
        }
    }
}

final class NewPasswordTests: XCTestCase {
    func testShortAndMismatchedPasswordsSayWhyOnceTyped() {
        XCTAssertNil(NewPassword("", confirmation: "").passwordError)
        XCTAssertFalse(NewPassword("", confirmation: "").isValid)
        let short = NewPassword("short", confirmation: "shorter")
        XCTAssertEqual(short.passwordError, "Use at least 12 characters.")
        XCTAssertEqual(short.confirmationError, "Passwords don’t match.")
        XCTAssertFalse(short.isValid)
        XCTAssertFalse(NewPassword("twelve chars", confirmation: "").isValid)
        let good = NewPassword("twelve chars", confirmation: "twelve chars")
        XCTAssertNil(good.passwordError)
        XCTAssertNil(good.confirmationError)
        XCTAssertTrue(good.isValid)
    }
}
