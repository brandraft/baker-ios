// swift-tools-version: 5.9

import PackageDescription

// The on-device meal diary: storage, schema versioning and export/import.
// Foundation-only so it builds and tests on Linux CI as well as Apple platforms.
let package = Package(
    name: "BakerLedger",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BakerLedger",
            targets: ["BakerLedger"]
        ),
    ],
    dependencies: [
        .package(path: "../BakerNutrition"),
    ],
    targets: [
        .target(
            name: "BakerLedger",
            dependencies: [.product(name: "BakerNutrition", package: "BakerNutrition")]
        ),
        .testTarget(
            name: "BakerLedgerTests",
            dependencies: ["BakerLedger"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
