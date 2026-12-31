import Foundation
import Observation
import RabbitEarsAPI

/// A third-party package an app ships, as the build's `open-source.json` lists it.
public struct OpenSourcePackage: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let version: String
    /// An SPDX license identifier.
    public let license: String
    public let text: String

    public var id: String { "\(name)@\(version)" }

    public init(name: String, version: String, license: String, text: String) {
        (self.name, self.version, self.license, self.text) = (name, version, license, text)
    }
}

extension Bundle {
    /// The list in the bundled `<name>.json`; a missing or malformed file reads as empty.
    func jsonList<T>(_ name: String, decode: (Data) throws -> [T]) -> [T] {
        guard let url = url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? decode(data)) ?? []
    }
}

/// The list of open-source packages each app bundles, written by `make licenses`, alphabetical.
public enum OpenSourceList {
    public static let resource = "open-source"

    public static func decode(_ data: Data) throws -> [OpenSourcePackage] {
        try JSONDecoder().decode([OpenSourcePackage].self, from: data)
    }

    /// A missing or malformed file reads as empty.
    public static func bundled() -> [OpenSourcePackage] {
        Bundle.main.jsonList(resource, decode: decode)
    }
}

extension Components.Schemas.CreditSource {
    /// Where its link goes, as the TV shows it in place of one: the host without `www.`.
    public var host: String {
        let host = URL(string: url)?.host(percentEncoded: false) ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Settings' Credits: the services the server uses, and the open-source packages this app bundles, one
/// of which may be open to its license.
@MainActor
@Observable
public final class CreditsModel {
    public private(set) var sources: [Components.Schemas.CreditSource] = []
    public private(set) var error: String?
    public let packages: [OpenSourcePackage]
    public private(set) var opened: OpenSourcePackage?
    @ObservationIgnored private let app: AppModel

    public init(app: AppModel, packages: [OpenSourcePackage] = OpenSourceList.bundled()) {
        (self.app, self.packages) = (app, packages)
    }

    /// The server's sources; a failure leaves the licenses, which are the app's own, readable.
    public func load() async {
        do {
            let client = try app.signedInClient()
            sources = try await client.getCredits().ok.body.json.sources
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
    }

    public func open(_ package: OpenSourcePackage) { opened = package }

    public func back() { opened = nil }
}
