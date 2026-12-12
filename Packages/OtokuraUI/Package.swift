// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OtokuraUI",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OtokuraUI",
            targets: ["OtokuraUI"]
        )
    ],
    dependencies: [
        .package(path: "../OtokuraCore"),
        .package(path: "../OtokuraAudio"),
        .package(path: "../OtokuraLibrary"),
        .package(path: "../OtokuraCloud")
    ],
    targets: [
        .target(
            name: "OtokuraUI",
            dependencies: [
                "OtokuraCore",
                "OtokuraAudio",
                "OtokuraLibrary",
                "OtokuraCloud"
            ]
        ),
        .testTarget(
            name: "OtokuraUITests",
            dependencies: ["OtokuraUI", "OtokuraCore"]
        )
    ]
)
