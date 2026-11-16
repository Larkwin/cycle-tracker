// swift-tools-version: 6.0
import PackageDescription

// CycleCore holds the app's pure logic. The library target has no dependencies.
// SwiftCheck is used only by the test target.
let package = Package(
    name: "CycleCore",
    platforms: [
        .iOS(.v17),
        // macOS is listed only so that `swift test` runs on the Mac host.
        .macOS(.v14),
    ],
    products: [
        .library(name: "CycleCore", targets: ["CycleCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/typelift/SwiftCheck.git", exact: "0.12.0"),
    ],
    targets: [
        .target(name: "CycleCore"),
        .testTarget(
            name: "CycleCoreTests",
            dependencies: [
                "CycleCore",
                .product(name: "SwiftCheck", package: "SwiftCheck"),
            ]
        ),
    ]
)
