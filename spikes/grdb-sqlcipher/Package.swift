// swift-tools-version:6.1
// Spike for task 1.2: GRDB + SQLCipher through Swift Package Manager.
//
// GRDB only links SQLCipher from a modified copy of its Package.swift.
// `scripts/fetch-grdb-sqlcipher.sh` clones GRDB at a fixed tag into
// `Vendor/GRDB.swift` and applies `grdb-sqlcipher.patch`.

import PackageDescription

let package = Package(
    name: "GRDBSQLCipherSpike",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "EncryptedStoreSpike", targets: ["EncryptedStoreSpike"]),
    ],
    dependencies: [
        .package(path: "Vendor/GRDB.swift"),
    ],
    targets: [
        .target(
            name: "EncryptedStoreSpike",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(
            name: "EncryptedStoreSpikeTests",
            dependencies: [
                "EncryptedStoreSpike",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
