import Foundation

/// The reverse-DNS name every identifier the apps register starts with: log subsystems, the keychain
/// service, queues and background sessions. The Top Shelf extension, which has no kit,
/// spells its App Group out.
public enum AppIdentifier {
    public static let base = "enterprises.legitimate.rabbit-ears"
}
