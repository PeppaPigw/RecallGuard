// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "RecallGuard",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "RecallGuardCore", targets: ["RecallGuardCore"]),
        .library(name: "RecallGuardStorage", targets: ["RecallGuardStorage"]),
        .executable(name: "RecallGuardApp", targets: ["RecallGuardApp"]),
    ],
    targets: [
        .target(
            name: "RecallGuardCore"
        ),
        .target(
            name: "RecallGuardStorage",
            dependencies: ["RecallGuardCore"]
        ),
        .executableTarget(
            name: "RecallGuardApp",
            dependencies: ["RecallGuardCore", "RecallGuardStorage"]
        ),
        .testTarget(
            name: "RecallGuardCoreTests",
            dependencies: ["RecallGuardCore", "RecallGuardStorage"]
        ),
    ]
)
