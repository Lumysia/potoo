// swift-tools-version: 6.2

import PackageDescription

let concurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let appLayer: [SwiftSetting] = concurrency + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Potoo",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "PotooInterface", targets: ["PotooInterface"]),
        .library(name: "PotooFakes", targets: ["PotooFakes"]),
        .library(name: "PotooBurrow", targets: ["PotooBurrow"]),
        .library(name: "PotooLibrary", targets: ["PotooLibrary"]),
        .library(name: "PotooInstall", targets: ["PotooInstall"]),
        .library(name: "PotooAppModel", targets: ["PotooAppModel"]),
        .library(name: "PotooAssembly", targets: ["PotooAssembly"]),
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
        .target(name: "PotooAppModel", dependencies: ["PotooInterface"], swiftSettings: appLayer),
        .target(name: "PotooAssembly", dependencies: ["PotooAppModel", "PotooFakes"], swiftSettings: appLayer),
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
        .testTarget(name: "PotooAppModelTests", dependencies: ["PotooAppModel", "PotooAssembly", "PotooFakes"], swiftSettings: appLayer),
    ]
)
