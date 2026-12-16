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
                "Models/AppInfo.swift",
                "Models/DTC.swift",
                "Models/MaintenanceConstants.swift",
                "Models/NetworkContracts.swift",
                "Models/FlexObject.swift",
                "Models/MessagePolicy.swift",
                "Models/MessageProbe.swift",
                "Models/ViewModels.swift",
                "Models/ViewModels+Telemetry.swift",
                "Services/CellHealthHistoryStore.swift",
                "Services/ControlPendingStore.swift",
                "Services/DateText.swift",
                "Services/HistoryStore.swift",
                "Services/MD5.swift",
                "Services/TyreHistoryStore.swift",
            ]
        ),
        .testTarget(
            name: "CarKeeperCoreTests",
            dependencies: ["CarKeeperCore"],
            path: "Packages/CarKeeperCore/Tests"
        ),
    ]
)
