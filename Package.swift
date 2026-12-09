// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EasyAgents",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "EasyAgents", targets: ["EasyAgents"]),
    ],
    targets: [
        // Pure Foundation: models, classification, data sources. No UI.
        .target(name: "QueueCore"),
        // The menu bar app.
        .executableTarget(name: "EasyAgents", dependencies: ["QueueCore"]),
        .testTarget(name: "QueueCoreTests", dependencies: ["QueueCore"]),
    ]
)
