import RabbitEarsAPI

/// What an Account page's avatar card offers the active profile: the Use Gravatar switch for an adult while the
/// server offers Gravatar, and the Monogram color picker whenever no Gravatar picture stands in for the monogram.
public struct AvatarSettings: Equatable, Sendable {
    public let offersGravatar: Bool
    /// The switch's value, and whether a Gravatar picture shows; false wherever the switch is not offered.
    public let usesGravatar: Bool

    public var showsColors: Bool { !usesGravatar }

    public init(profile: Account, serverGravatar: Bool) {
        offersGravatar = serverGravatar && profile.kind == .adult
        usesGravatar = offersGravatar && profile.useGravatar != false
    }
}

extension AppModel {
    /// The active profile's avatar card; nil before one is.
    public var avatarSettings: AvatarSettings? {
        activeProfile.map { AvatarSettings(profile: $0, serverGravatar: me?.gravatar == true) }
    }

    public func setUseGravatar(_ on: Bool) async throws {
        guard let profile = activeProfile else { throw AppError.signedOut }
        try await savePreferences(for: profile, color: nil, hideKidsContent: nil, useGravatar: on)
    }

    /// `hex` as the server's palette names it.
    public func setMonogramColor(_ hex: String) async throws {
        guard let profile = activeProfile else { throw AppError.signedOut }
        try await savePreferences(for: profile, color: hex, hideKidsContent: nil)
    }
}
