// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "KeyboardUI",
    platforms: [
        .iOS(.v26),
    ],
    products: [
        .library(
            name: "KeyboardUI",
            targets: ["KeyboardUI"]
        ),
    ],
    dependencies: [
        .package(path: "../RimeEngine"),
    ],
    targets: [
        .target(
            name: "KeyboardUI",
            dependencies: [
                .product(name: "RimeEngine", package: "RimeEngine"),
            ],
            path: "Sources/KeyboardUI"
        ),
    ]
)
