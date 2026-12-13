// swift-tools-version: 6.2

import PackageDescription

let concurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Potoo",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "PotooInterface", targets: ["PotooInterface"]),
        .library(name: "PotooFakes", targets: ["PotooFakes"]),
        .library(name: "PotooBurrow", targets: ["PotooBurrow"]),
        .library(name: "PotooLibrary", targets: ["PotooLibrary"]),
        .library(name: "PotooInstall", targets: ["PotooInstall"]),
        .library(name: "PotooNxnative", targets: ["PotooNxnative"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
        .package(url: "https://github.com/Lumysia/burrow.git", revision: "f610330ed2869c72a6a783825e7665f7d50f8faa"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        .target(name: "PotooInterface", dependencies: [.product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .target(name: "PotooFakes", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(
            name: "PotooBurrow",
            dependencies: ["PotooInterface", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: concurrency
        ),
        .target(
            name: "PotooLibrary",
            dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: concurrency
        ),
        .target(
            name: "PotooInstall",
            dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: concurrency
        ),
        .target(name: "NxnativeSaveSync", exclude: ["vendor"]),
        .target(name: "PotooNxnative", dependencies: ["PotooInterface", "NxnativeSaveSync", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .testTarget(name: "PotooInterfaceTests", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooFakesTests", dependencies: ["PotooFakes"], swiftSettings: concurrency),
        .testTarget(
            name: "PotooInstallTests",
            dependencies: ["PotooInstall", "PotooLibrary", "PotooFakes", .product(name: "BurrowFake", package: "burrow")],
            swiftSettings: concurrency
        ),
        .testTarget(
            name: "PotooLibraryTests",
            dependencies: ["PotooLibrary", "PotooFakes", .product(name: "BurrowFake", package: "burrow")],
            swiftSettings: concurrency
        ),
        .target(name: "PotooSettings", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .target(name: "PotooConvert", dependencies: ["PotooInterface", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .executableTarget(name: "potoo-convert", dependencies: ["PotooConvert"], swiftSettings: concurrency),
        .testTarget(name: "PotooConvertTests", dependencies: ["PotooConvert"], resources: [.copy("Fixtures")], swiftSettings: concurrency),
        .target(name: "PotooSaves", dependencies: ["PotooInterface", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooSavesTests", dependencies: ["PotooSaves", "PotooPlay", "PotooFakes"], swiftSettings: concurrency),
        .target(name: "PotooICloud", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooICloudTests", dependencies: ["PotooICloud"], swiftSettings: concurrency),
        .target(name: "PotooPlay", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooPlayTests", dependencies: ["PotooPlay", "PotooFakes", .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooSettingsTests", dependencies: ["PotooSettings", "PotooFakes", .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooNxnativeTests", dependencies: ["PotooNxnative"], swiftSettings: concurrency),
    ]
)
