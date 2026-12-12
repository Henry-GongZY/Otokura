// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OtokuraAudio",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OtokuraAudio",
            targets: ["OtokuraAudio"]
        )
    ],
    dependencies: [
        .package(path: "../OtokuraCore"),
        .package(path: "../OtokuraCloud"),
        .package(path: "../OtokuraLibrary")
    ],
    targets: [
        .target(
            name: "OtokuraAudio",
            dependencies: ["OtokuraCore", "OtokuraCloud", "OtokuraLibrary"]
        ),
        .testTarget(
            name: "OtokuraAudioTests",
            dependencies: ["OtokuraAudio", "OtokuraCore"]
        )
    ]
)
