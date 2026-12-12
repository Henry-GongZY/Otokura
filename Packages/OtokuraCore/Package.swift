// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OtokuraCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OtokuraCore",
            targets: ["OtokuraCore"]
        )
    ],
    targets: [
        .target(
            name: "OtokuraCore"
        ),
        .testTarget(
            name: "OtokuraCoreTests",
            dependencies: ["OtokuraCore"]
        )
    ]
)
