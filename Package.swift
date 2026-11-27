// swift-tools-version:6.0
import PackageDescription

// NutriPlan as a Pocket module and as a standalone app. Inside the hub this package sits next
// to pocket-kit (../pocket-kit); for standalone work keep pocket-kit cloned next to it.
// The standalone app (Standalone/) wraps the same product.
let package = Package(
    name: "nutriplan",
    defaultLocalization: "uk",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "NutriPlan", targets: ["NutriPlan"]),
    ],
    dependencies: [
        .package(name: "pocket-kit", path: "../pocket-kit"),
    ],
    targets: [
        // Model, shopping/nutrition rules, CSV, backup format, prompts, Claude request
        // building and parsing, on-device recipe text parsing, localized strings. No UI, no storage.
        .target(name: "NutriPlanCore", resources: [.process("Resources")]),
        // SQLite store in the module's storage directory, automatic backups.
        .target(name: "NutriPlanStorage", dependencies: ["NutriPlanCore"]),
        // Screens, providers (Claude, on-device OCR, Tesco links), reminders and the hub entry point.
        .target(
            name: "NutriPlan",
            dependencies: [
                "NutriPlanCore",
                "NutriPlanStorage",
                .product(name: "PocketKit", package: "pocket-kit"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "NutriPlanCoreTests", dependencies: ["NutriPlanCore"]),
        .testTarget(name: "NutriPlanStorageTests", dependencies: ["NutriPlanStorage"]),
    ],
    swiftLanguageModes: [.v5]
)
