// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Banjoman",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/alladinian/Tuna", branch: "master"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Banjoman",
            dependencies: [
                .product(name: "Tuna", package: "Tuna"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Banjoman",
            resources: [.copy("Data/Seed/seed_data.json"), .copy("Resources/GeneralUser GS.sf2"), .copy("Resources/AppIcon.icns")]
        ),
        .testTarget(
            name: "BanjomanTests",
            dependencies: ["Banjoman"],
            path: "Tests/BanjomanTests"
        ),
    ]
)