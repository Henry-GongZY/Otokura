// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PanMusicAudio",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PanMusicAudio",
            targets: ["PanMusicAudio"]
        )
    ],
    dependencies: [
        .package(path: "../PanMusicCore"),
        .package(path: "../PanMusicCloud"),
        .package(path: "../PanMusicLibrary")
    ],
    targets: [
        .target(
            name: "PanMusicAudio",
            dependencies: ["PanMusicCore", "PanMusicCloud", "PanMusicLibrary"]
        ),
        .testTarget(
            name: "PanMusicAudioTests",
            dependencies: ["PanMusicAudio", "PanMusicCore"]
        )
    ]
)
