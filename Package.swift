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
    ],
    targets: [
        .target(name: "PotooInterface", swiftSettings: concurrency),
        .target(name: "PotooFakes", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooInterfaceTests", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooFakesTests", dependencies: ["PotooFakes"], swiftSettings: concurrency),
    ]
)
