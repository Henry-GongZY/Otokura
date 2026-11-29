// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PanMusicCloud",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PanMusicCloud",
            targets: ["PanMusicCloud"]
        )
    ],
    dependencies: [
        .package(path: "../PanMusicCore")
    ],
    targets: [
        .target(
            name: "PanMusicCloud",
            dependencies: ["PanMusicCore"]
        ),
        .testTarget(
            name: "PanMusicCloudTests",
            dependencies: ["PanMusicCloud", "PanMusicCore"]
        )
    ]
)
