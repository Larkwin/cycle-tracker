// swift-tools-version: 6.0
import PackageDescription

// CycleStore keeps the app's raw data in one SQLCipher database on the device
// (design.md, "LogStore and view models" and "Data Models > On device").
//
// GRDB comes from the patched copy in ../GRDB.swift, which links SQLCipher in
// place of the system SQLite (docs/spike-grdb-sqlcipher.md). Nothing else in
// the app may link the system SQLite: no `import SQLite3`, no libsqlite3.tbd,
// and no package that depends on upstream GRDB.
let package = Package(
    name: "CycleStore",
    platforms: [
        .iOS(.v17),
        // macOS is listed only so that `swift test` runs on the Mac host.
        .macOS(.v14),
    ],
    products: [
        .library(name: "CycleStore", targets: ["CycleStore"]),
    ],
    dependencies: [
        .package(path: "../CycleCore"),
        .package(path: "../GRDB.swift"),
    ],
    targets: [
        .target(
            name: "CycleStore",
            dependencies: [
                .product(name: "CycleCore", package: "CycleCore"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "CycleStoreTests",
            dependencies: [
                "CycleStore",
                .product(name: "CycleCore", package: "CycleCore"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ]
)
