// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "LuxCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "LuxCore",
            targets: ["LuxCore"]
        ),
    ],
    targets: [
        .target(
            name: "LuxCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "LuxCoreTests",
            dependencies: ["LuxCore"]
        ),
    ]
)
