// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ScriptTracker",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "ScriptTracker",
            targets: ["ScriptTracker"]
        )
    ],
    targets: [
        .executableTarget(
            name: "ScriptTracker",
            path: "Sources/ScriptTracker"
        ),
        .testTarget(
            name: "ScriptTrackerTests",
            dependencies: ["ScriptTracker"],
            path: "Tests/ScriptTrackerTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
