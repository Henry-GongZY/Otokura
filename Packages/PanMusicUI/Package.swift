// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PanMusicUI",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PanMusicUI",
            targets: ["PanMusicUI"]
        )
    ],
    dependencies: [
        .package(path: "../PanMusicCore"),
        .package(path: "../PanMusicAudio"),
        .package(path: "../PanMusicLibrary"),
        .package(path: "../PanMusicCloud")
    ],
    targets: [
        .target(
            name: "PanMusicUI",
            dependencies: [
                "PanMusicCore",
                "PanMusicAudio",
                "PanMusicLibrary",
                "PanMusicCloud"
            ]
        ),
        .testTarget(
            name: "PanMusicUITests",
            dependencies: ["PanMusicUI", "PanMusicCore"]
        )
    ]
)
