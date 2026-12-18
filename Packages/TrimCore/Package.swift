// swift-tools-version: 6.0
import PackageDescription

// The edit engine. Foundation only, so it builds and tests on Windows, Linux and Apple platforms.
let package = Package(
    name: "TrimCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TrimCore", targets: ["TrimCore"])],
    targets: [
        .target(name: "TrimCore"),
        .testTarget(name: "TrimCoreTests", dependencies: ["TrimCore"]),
    ]
)
