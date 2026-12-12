// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OtokuraCloud",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OtokuraCloud",
            targets: ["OtokuraCloud"]
        )
    ],
    dependencies: [
        .package(path: "../OtokuraCore"),
        .package(url: "https://github.com/amosavian/AMSMB2.git", from: "4.0.0"),
    ],
    targets: [
        .target(
            name: "OtokuraCloud",
            dependencies: [
                "OtokuraCore",
                .product(name: "AMSMB2", package: "AMSMB2"),
            ]
        ),
        .testTarget(
            name: "OtokuraCloudTests",
            dependencies: ["OtokuraCloud", "OtokuraCore"]
        )
    ]
)
