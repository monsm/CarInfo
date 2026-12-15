// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CarKeeperCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "CarKeeperCore", targets: ["CarKeeperCore"]),
    ],
    targets: [
        .target(
            name: "CarKeeperCore",
            path: "CarKeeper/CarKeeper",
            exclude: ["Resources"],
            sources: [
                "Models/DriveScore.swift",
                "Models/CommandOutcome.swift",
                "Services/PollingPolicy.swift",
                "Models/ApiModels.swift",
                "Features/Control/ControlBody.swift",
            ]
        ),
        .testTarget(
            name: "CarKeeperCoreTests",
            dependencies: ["CarKeeperCore"],
            path: "Packages/CarKeeperCore/Tests"
        ),
    ]
)
