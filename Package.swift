// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Heady",
    platforms: [.macOS("14.4")],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2")
    ],
    targets: [
        .target(name: "HeadyKit"),
        .target(name: "SoundDSP"),
        .executableTarget(name: "Heady", dependencies: [
            "HeadyKit", "SoundDSP", .product(name: "Sparkle", package: "Sparkle")
        ], linkerSettings: [
            .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
        ]),
        .executableTarget(name: "Checks", dependencies: ["HeadyKit", "SoundDSP"])
    ]
)
