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
        .library(name: "PotooNxnative", targets: ["PotooNxnative"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
    ],
    targets: [
        .target(name: "PotooInterface", dependencies: [.product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .target(name: "PotooFakes", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(name: "NxnativeSaveSync", exclude: ["vendor"]),
        .target(name: "PotooNxnative", dependencies: ["PotooInterface", "NxnativeSaveSync", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .testTarget(name: "PotooInterfaceTests", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooFakesTests", dependencies: ["PotooFakes"], swiftSettings: concurrency),
        .testTarget(name: "PotooNxnativeTests", dependencies: ["PotooNxnative"], swiftSettings: concurrency),
    ]
)
