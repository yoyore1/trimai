// swift-tools-version: 6.0
import PackageDescription

// AVFoundation work: frames now, then playback and export. Needs a Mac to build.
let package = Package(
    name: "TrimMedia",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TrimMedia", targets: ["TrimMedia"])],
    dependencies: [.package(path: "../TrimCore")],
    targets: [
        .target(name: "TrimMedia", dependencies: ["TrimCore"]),
        .testTarget(name: "TrimMediaTests", dependencies: ["TrimMedia"]),
    ],
    swiftLanguageModes: [.v5]
)
