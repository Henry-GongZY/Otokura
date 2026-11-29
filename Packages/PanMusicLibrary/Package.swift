// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PanMusicLibrary",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PanMusicLibrary",
            targets: ["PanMusicLibrary"]
        )
    ],
    dependencies: [
        .package(path: "../PanMusicCore"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "PanMusicLibrary",
            dependencies: [
                "PanMusicCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "PanMusicLibraryTests",
            dependencies: ["PanMusicLibrary", "PanMusicCore"]
        )
    ]
)
