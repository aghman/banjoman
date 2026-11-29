// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Banjoman",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/vadymmarkov/Beethoven", from: "4.0.0"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Banjoman",
            dependencies: [
                .product(name: "Beethoven", package: "Beethoven"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Banjoman"
        ),
    ]
)