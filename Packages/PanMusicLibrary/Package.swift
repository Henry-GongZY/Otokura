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
        .package(path: "../PanMusicCore")
    ],
    targets: [
        .target(
            name: "PanMusicLibrary",
            dependencies: ["PanMusicCore"]
        ),
        .testTarget(
            name: "PanMusicLibraryTests",
            dependencies: ["PanMusicLibrary", "PanMusicCore"]
        )
    ]
)
