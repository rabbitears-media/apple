// swift-tools-version: 6.0
// Build-time tooling only: pins the OpenAPI generator that writes ../api,
// and replay-fingerprint, which hashes the request shapes a spec replays.
import PackageDescription

let package = Package(
    name: "RabbitEarsTools",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", exact: "1.14.4"),
        .package(url: "https://github.com/jpsim/Yams", exact: "6.2.2"),
    ],
    targets: [
        .executableTarget(name: "replay-fingerprint", dependencies: [.product(name: "Yams", package: "Yams")])
    ]
)
