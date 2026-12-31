// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Heady",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "HeadyKit"),
        .target(name: "SoundDSP"),
        .executableTarget(name: "Heady", dependencies: ["HeadyKit", "SoundDSP"]),
        .executableTarget(name: "Checks", dependencies: ["HeadyKit", "SoundDSP"])
    ]
)
