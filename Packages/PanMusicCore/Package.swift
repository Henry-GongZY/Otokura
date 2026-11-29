// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PanMusicCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PanMusicCore",
            targets: ["PanMusicCore"]
        )
    ],
    targets: [
        .target(
            name: "PanMusicCore"
        ),
        .testTarget(
            name: "PanMusicCoreTests",
            dependencies: ["PanMusicCore"]
        )
    ]
)
