// swift-tools-version: 6.0
import Foundation
import PackageDescription

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Tests/OmniSignCoreTests/Fixtures")
let package = Package(
    name: "OmniSign",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OmniSignCore", targets: ["OmniSignCore"]),
        .executable(name: "OmniSignApp", targets: ["OmniSignApp"])
    ],
    targets: [
        .target(name: "OmniSignCore"),
        .executableTarget(name: "OmniSignApp", dependencies: ["OmniSignCore"]),
        .testTarget(name: "OmniSignAppTests", dependencies: ["OmniSignApp", "OmniSignCore"]),
        .testTarget(name: "OmniSignCoreTests", dependencies: ["OmniSignCore"],
                    resources: FileManager.default.fileExists(atPath: fixtures.path) ? [.copy("Fixtures")] : [])
    ]
)
