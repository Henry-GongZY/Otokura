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
        .package(path: "../PanMusicCore"),
        .package(url: "https://github.com/amosavian/AMSMB2.git", from: "4.0.0"),
    ],
    targets: [
        .target(
            name: "PanMusicCloud",
            dependencies: [
                "PanMusicCore",
                .product(name: "AMSMB2", package: "AMSMB2"),
            ]
        ),
        .testTarget(
            name: "PanMusicCloudTests",
            dependencies: ["PanMusicCloud", "PanMusicCore"]
        )
    ]
)
