// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OtokuraLibrary",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OtokuraLibrary",
            targets: ["OtokuraLibrary"]
        )
    ],
    dependencies: [
        .package(path: "../OtokuraCore"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "OtokuraLibrary",
            dependencies: [
                "OtokuraCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "OtokuraLibraryTests",
            dependencies: ["OtokuraLibrary", "OtokuraCore"]
        )
    ]
)
