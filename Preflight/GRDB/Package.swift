// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StorageProbe",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1")
    ],
    targets: [
        .executableTarget(name: "StorageProbe", dependencies: [
            .product(name: "GRDB", package: "GRDB.swift")
        ])
    ]
)
