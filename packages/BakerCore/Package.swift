// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "baker",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BakerCore",
            targets: ["BakerCore"]
        ),
    ],
    dependencies: [
        .package(path: "../BakerLedger"),
        .package(path: "../BakerNutrition"),
        .package(path: "../BakerCloud"),
        .package(path: "../BakerFoodFacts"),
    ],
    targets: [
        .target(
            name: "BakerCore",
            dependencies: [
                .product(name: "BakerLedger", package: "BakerLedger"),
                .product(name: "BakerNutrition", package: "BakerNutrition"),
                .product(name: "BakerCloud", package: "BakerCloud"),
                .product(name: "BakerFoodFacts", package: "BakerFoodFacts"),
            ]
        ),
        .testTarget(
            name: "BakerCoreTests",
            dependencies: ["BakerCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
