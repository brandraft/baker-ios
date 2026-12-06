// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "BakerCloud",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BakerCloud",
            targets: ["BakerCloud"]
        ),
    ],
    dependencies: [
        .package(path: "../BakerNutrition"),
    ],
    targets: [
        .target(
            name: "BakerCloud",
            dependencies: [.product(name: "BakerNutrition", package: "BakerNutrition")]
        ),
        .testTarget(
            name: "BakerCloudTests",
            dependencies: ["BakerCloud"]
        ),
    ]
)
