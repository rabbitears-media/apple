/// The four PIN dots: digits typed so far, never shown.
public struct PinEntry: Equatable, Sendable {
    public static let length = 4
    public private(set) var digits = ""

    public init() {}

    /// Adds a digit; true once the PIN is complete and ready to submit.
    public mutating func type(_ character: Character) -> Bool {
        guard character.isASCII, character.isNumber, digits.count < Self.length else { return false }
        digits.append(character)
        return digits.count == Self.length
    }

    public mutating func deleteBackward() {
        if !digits.isEmpty { digits.removeLast() }
    }

    public mutating func clear() { digits = "" }

    public var accessibilityLabel: String { "PIN, \(digits.count) of \(Self.length) digits entered" }
}

/// A PIN being set with its confirmation, as the Set PIN screens check it before the server does.
public struct NewPin {
    public var pin: String
    public var confirmation: String

    public init(_ pin: String, confirmation: String) {
        self.pin = pin
        self.confirmation = confirmation
    }

    /// Shown once something is typed.
    public var confirmationError: String? {
        !confirmation.isEmpty && confirmation != pin ? "PINs don’t match." : nil
    }

    public var isValid: Bool {
        pin.count == PinEntry.length && pin.allSatisfy { $0.isASCII && $0.isNumber } && confirmation == pin
    }
}
