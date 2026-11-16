// swift-tools-version: 6.0
import PackageDescription

// CycleFeatures holds the app's view models (design.md, "LogStore and view
// models" and "Atomic recalculation"). Each is a MainActor `@Observable` class
// that writes through CycleStore and derives what screens show with the pure
// CycleCore.
//
// It is a package rather than part of the app target so that its tests run
// with `swift test` on the Mac against a real encrypted store, without a
// simulator. SwiftCheck is used only by the test target, pinned like CycleCore's.
let package = Package(
    name: "CycleFeatures",
    platforms: [
        .iOS(.v17),
        // macOS is listed only so that `swift test` runs on the Mac host.
        .macOS(.v14),
    ],
    products: [
        .library(name: "CycleFeatures", targets: ["CycleFeatures"]),
    ],
    dependencies: [
        .package(path: "../CycleCore"),
        .package(path: "../CycleStore"),
        .package(url: "https://github.com/typelift/SwiftCheck.git", exact: "0.12.0"),
    ],
    targets: [
        .target(
            name: "CycleFeatures",
            dependencies: [
                .product(name: "CycleCore", package: "CycleCore"),
                .product(name: "CycleStore", package: "CycleStore"),
            ]
        ),
        .testTarget(
            name: "CycleFeaturesTests",
            dependencies: [
                "CycleFeatures",
                .product(name: "CycleCore", package: "CycleCore"),
                .product(name: "CycleStore", package: "CycleStore"),
                .product(name: "SwiftCheck", package: "SwiftCheck"),
            ]
        ),
    ]
)
