import Foundation

/// A server that answered, but with what this build can't use, named by the version its Health gives.
public enum VersionMismatch: Equatable, Sendable {
    /// The server is older than `ActionQueue.replayVersion`.
    case serverBehind(host: String, server: String)
    /// The server is not too old, yet its answers don't read: one of the two is newer than the other knows.
    /// A nil `server` is a Health that answered but did not read either.
    case differs(host: String, server: String?)
    /// The server refused this build as older than the oldest it still supports.
    case clientBehind(host: String)

    public var title: String {
        switch self {
        case .serverBehind: "This server needs an update"
        case .differs: "This app and the server don’t match"
        case .clientBehind: "This app needs an update"
        }
    }

    public var detail: String {
        switch self {
        case .serverBehind(let host, let server):
            "\(host) runs Rabbit Ears \(server). This app needs \(ActionQueue.replayVersion) or later."
        case .differs(let host, let server?):
            "\(host) runs Rabbit Ears \(server); this app was built for \(ActionQueue.apiVersion). "
                + "Update whichever is older."
        case .differs(let host, nil):
            "\(host) runs a Rabbit Ears this app can’t read; this app was built for \(ActionQueue.apiVersion). "
                + "Update whichever is older."
        case .clientBehind(let host):
            "\(host) no longer supports this version. Update Rabbit Ears to continue."
        }
    }

    /// Whether `version` is older than `floor`, by their numbers.
    static func precedes(_ version: String, _ floor: String) -> Bool {
        numbers(version).lexicographicallyPrecedes(numbers(floor))
    }

    private static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }
}
