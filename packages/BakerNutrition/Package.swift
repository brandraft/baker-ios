// swift-tools-version: 5.9

import PackageDescription

// Foundation-only so the deterministic nutrition core builds and tests on Linux CI
// as well as Apple platforms. Keep UI and persistence out of this package.
let package = Package(
    name: "BakerNutrition",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BakerNutrition",
            targets: ["BakerNutrition"]
        ),
    ],
    targets: [
        .target(
            name: "BakerNutrition",
            resources: [.copy("FoodBank")]
        ),
        .testTarget(
            name: "BakerNutritionTests",
            dependencies: ["BakerNutrition"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
