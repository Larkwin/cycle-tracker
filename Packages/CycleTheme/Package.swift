// swift-tools-version: 6.0
import PackageDescription

// CycleTheme is the app's visual system (design.md, "UI"; README.md here):
// the six neutral themes and the three Kiroween costume variants, the fixed
// tracker, category and bleed colours, type, the SF Symbols allow-list, the
// motion rules, and the costume start-up animations with their timelines and
// sounds.
//
// It is a package rather than part of the app target so that the token and
// contrast tests run with `swift test` on the Mac, without a simulator, as
// CycleCore's do. CycleCore itself must stay free of SwiftUI (its PurityTests),
// so the theme cannot live there. It depends on CycleCore only for the tracker,
// share category and calendar mark enums that colours and shapes are keyed by.
let package = Package(
    name: "CycleTheme",
    platforms: [
        .iOS(.v17),
        // macOS is listed only so that `swift test` runs on the Mac host.
        .macOS(.v14),
    ],
    products: [
        .library(name: "CycleTheme", targets: ["CycleTheme"]),
    ],
    dependencies: [
        .package(path: "../CycleCore"),
    ],
    targets: [
        .target(
            name: "CycleTheme",
            dependencies: [.product(name: "CycleCore", package: "CycleCore")],
            // The font files and their SIL Open Font License texts, copied as a
            // folder so the licences ship next to the fonts. The costume
            // timelines are byte-identical copies of docs/costume-launch/
            // <variant>/timeline.json (CostumeTimelineTests checks them).
            resources: [.copy("Fonts"), .copy("Sounds"), .copy("Timelines")]
        ),
        .testTarget(
            name: "CycleThemeTests",
            dependencies: [
                "CycleTheme",
                .product(name: "CycleCore", package: "CycleCore"),
            ]
        ),
    ]
)
