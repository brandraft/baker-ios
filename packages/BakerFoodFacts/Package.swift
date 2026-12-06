// swift-tools-version: 5.9

import PackageDescription

// Barcode lookups against Open Food Facts: one GET per scanned or typed barcode, mapped to
// per-100 g nutrients. Foundation-only so it builds and tests on Linux CI; the transport is
// injected so tests and dev routes never touch the network.
let package = Package(
    name: "BakerFoodFacts",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BakerFoodFacts",
            targets: ["BakerFoodFacts"]
        ),
    ],
    dependencies: [
        .package(path: "../BakerNutrition"),
    ],
    targets: [
        .target(
            name: "BakerFoodFacts",
            dependencies: [.product(name: "BakerNutrition", package: "BakerNutrition")]
        ),
        .testTarget(
            name: "BakerFoodFactsTests",
            dependencies: ["BakerFoodFacts"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
