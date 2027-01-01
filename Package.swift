// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SoundLens",
    platforms: [.macOS(.v26)],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1")],
    targets: [
        .target(name: "Audio"),
        .target(name: "Storage", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "Core", dependencies: ["Audio", "Storage"]),
        .executableTarget(name: "SoundLens", dependencies: ["Core", "Audio", "Storage"]),
        .executableTarget(name: "Evaluate", dependencies: ["Core", "Audio", "Storage"]),
        .testTarget(name: "AudioTests", dependencies: ["Audio"]),
        .testTarget(name: "StorageTests", dependencies: ["Storage"]),
        .testTarget(name: "CoreTests", dependencies: ["Core", "Audio", "Storage"])
    ]
)
