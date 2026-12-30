// swift-tools-version: 6.2

import PackageDescription

#if compiler(>=6.4) && !compiler(>=6.4.4)
#error("Swift 6.4 before 6.4.4 (Xcode 27 before 27.3) builds a Potoo that crashes at launch: swiftlang/swift#92915")
#endif

let concurrency: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let appLayer: [SwiftSetting] = concurrency + [.defaultIsolation(MainActor.self)]

struct Engine {
    enum Code { case inTheApp, downloaded }
    enum CodeWriting { case never, canDoWithout, always }
    enum Preparing { case onTheDevice, onABuildHost }

    var flag: String
    var modules: [String]
    var platforms: [Platform]
    var code: Set<Code>
    var writesCode: CodeWriting
    var prepared: Set<Preparing>
    var framework: String?
}

let engines = [
    Engine(flag: "ENGINE_NXNATIVE", modules: ["PotooConsole", "PotooKeeping", "PotooNxnative", "PotooRoomServer", "PotooSigning", "PotooSystem"], platforms: [.iOS, .macOS], code: [.downloaded], writesCode: .never, prepared: [.onABuildHost]),
    Engine(flag: "ENGINE_MACNATIVE", modules: ["PotooGameApps", "PotooKeeping", "PotooLoopback", "PotooMacNative", "PotooNxnative"], platforms: [.macOS], code: [.downloaded], writesCode: .never, prepared: [.onABuildHost]),
    Engine(flag: "ENGINE_S2ARM", modules: ["PotooGameApps", "PotooKeeping", "PotooLoopback", "PotooNxnative", "PotooS2Arm"], platforms: [.macOS], code: [.downloaded], writesCode: .never, prepared: [.onABuildHost]),
    Engine(flag: "ENGINE_PPSSPP", modules: ["NxnativeSaveSync", "PotooGameApps", "PotooInProcess", "PotooKeeping", "PotooLoopback", "PotooPPSSPP", "PotooPSP", "PotooParts"], platforms: [.iOS, .macOS], code: [.inTheApp, .downloaded], writesCode: .canDoWithout, prepared: [.onTheDevice, .onABuildHost], framework: "PPSSPP"),
    Engine(flag: "ENGINE_TRIBESPAD", modules: ["PotooGameApps", "PotooKeeping", "PotooLoopback", "PotooPC", "PotooTribesPad"], platforms: [.macOS], code: [.downloaded], writesCode: .never, prepared: [.onABuildHost]),
]

func linkedEngines(_ name: String, code: Set<Engine.Code>, prepared ways: Set<Engine.Preparing>, where fits: (Engine) -> Bool = { _ in true }) -> Target {
    let linked = engines.filter { !$0.code.isDisjoint(with: code) && !$0.prepared.isDisjoint(with: ways) && fits($0) }
    let modules = Set(linked.flatMap(\.modules)).sorted().map { module in
        let platforms = [Platform.iOS, .macOS].filter { platform in linked.contains { $0.modules.contains(module) && $0.platforms.contains(platform) } }
        return Target.Dependency.target(name: module, condition: .when(platforms: platforms))
    }
    var flags = linked.map { SwiftSetting.define($0.flag, .when(platforms: $0.platforms)) }
    if ways.contains(.onABuildHost), linked.contains(where: { $0.prepared.contains(.onABuildHost) }) { flags.append(.define("BUILD_HOSTS")) }
    if code.contains(.downloaded), linked.contains(where: { $0.code.contains(.downloaded) }) { flags.append(.define("DOWNLOADED_CODE")) }
    let frameworks = code == [.inTheApp] ? linked.compactMap(\.framework).map { Target.Dependency.target(name: $0, condition: .when(platforms: [.iOS])) } : []
    return .target(name: name, dependencies: ["PotooInterface"] + modules + frameworks, swiftSettings: concurrency + flags)
}

let package = Package(
    name: "Potoo",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "PotooInterface", targets: ["PotooInterface"]),
        .library(name: "PotooFakes", targets: ["PotooFakes"]),
        .library(name: "PotooBurrow", targets: ["PotooBurrow"]),
        .library(name: "PotooBell", targets: ["PotooBell"]),
        .library(name: "PotooLibrary", targets: ["PotooLibrary"]),
        .library(name: "PotooInstall", targets: ["PotooInstall"]),
        .library(name: "PotooNxnative", targets: ["PotooNxnative"]),
        .library(name: "PotooBuildHost", targets: ["PotooBuildHost"]),
        .library(name: "NXNativeBuild", targets: ["NXNativeBuild"]),
        .executable(name: "nx2potoo", targets: ["nx2potoo"]),
        .library(name: "NX2PotooCommands", targets: ["NX2PotooCommands"]),
        .library(name: "PotooBuildClient", targets: ["PotooBuildClient"]),
        .library(name: "PotooAppModel", targets: ["PotooAppModel"]),
        .library(name: "PotooAssembly", targets: ["PotooAssembly"]),
        .library(name: "PotooConsole", targets: ["PotooConsole"]),
        .library(name: "PotooMacHost", targets: ["PotooMacHost"]),
        .library(name: "PotooEnginesOpen", targets: ["PotooEnginesOpen"]),
        .library(name: "PotooEnginesStore", targets: ["PotooEnginesStore"]),
        .library(name: "PotooSigning", targets: ["PotooSigning"]),
        .library(name: "PotooSessionProgram", targets: ["PotooSessionProgram"]),
        .library(name: "PotooUpdates", targets: ["PotooUpdates"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.7.6"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
        .package(url: "https://github.com/potoo-app/burrow.git", revision: "a151e26403c86f56be92719c98811a62d7359fba"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.3"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
        .package(url: "https://github.com/potoo-app/nxroomserver.git", exact: "0.15.6"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.21"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "PotooInterface", dependencies: [.product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .target(name: "PotooFakes", dependencies: ["PotooInterface", "PotooTestSupport"], swiftSettings: concurrency),
        .target(name: "PotooOutbox", dependencies: ["PotooInterface", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .target(name: "PotooTestSupport", path: "Tests/PotooTestSupport", swiftSettings: concurrency),
        .testTarget(name: "PotooOutboxTests", dependencies: ["PotooOutbox", "PotooInterface", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .target(
            name: "PotooBurrow",
            dependencies: ["PotooInterface", "PotooOutbox", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: concurrency
        ),
        .target(name: "PotooBell", dependencies: ["PotooInterface", .product(name: "Crypto", package: "swift-crypto"), .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooBellTests", dependencies: ["PotooBell", "PotooInterface", "PotooTestSupport", .product(name: "Crypto", package: "swift-crypto"), .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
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
        .target(
            name: "PotooSigning",
            dependencies: ["PotooInterface", .product(name: "SwiftASN1", package: "swift-asn1"), .product(name: "Crypto", package: "swift-crypto"), .product(name: "CryptoExtras", package: "swift-crypto")],
            swiftSettings: concurrency
        ),
        .testTarget(name: "PotooSigningTests", dependencies: ["PotooSigning", "PotooInterface"], swiftSettings: concurrency),
        .target(name: "NxnativeSaveSync", exclude: ["vendor"]),
        .target(name: "PotooLoopback", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooInProcess", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooInProcessTests", dependencies: ["PotooInProcess", "PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooParts", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooKeeping", dependencies: ["PotooInProcess", "PotooInterface", "PotooSystem", "NxnativeSaveSync", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .target(name: "PotooNxnative", dependencies: ["PotooInProcess", "PotooInterface", "PotooKeeping", "PotooLoopback", "PotooParts", "PotooSigning", .product(name: "Crypto", package: "swift-crypto"), .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: concurrency),
        .target(name: "PotooGameApps", dependencies: ["PotooInterface", "PotooKeeping", "PotooLoopback", "PotooParts"], swiftSettings: concurrency),
        .testTarget(name: "PotooGameAppsTests", dependencies: ["PotooGameApps", "PotooInterface", "PotooKeeping", "PotooLoopback", "PotooTestSupport"], swiftSettings: concurrency),
        .target(name: "PotooSessionProgram", dependencies: ["PotooGameApps", "PotooICloud", "PotooInterface", "PotooKeeping", "PotooMacNative", "PotooNxnative", "PotooPPSSPP", "PotooS2Arm", "PotooSaveSync", "PotooSystem", "PotooTribesPad"], swiftSettings: concurrency),
        .target(name: "PotooMacNative", dependencies: ["PotooGameApps", "PotooInterface", "PotooKeeping", "PotooNxnative"], swiftSettings: concurrency),
        .target(name: "PotooS2Arm", dependencies: ["PotooConsole", "PotooGameApps", "PotooInterface", "PotooKeeping", "PotooNxnative"], swiftSettings: concurrency),
        .target(
            name: "PotooBuildHost",
            dependencies: ["PotooInterface", "PotooOutbox", .product(name: "GRDB", package: "GRDB.swift"), .product(name: "Subprocess", package: "swift-subprocess")],
            swiftSettings: concurrency
        ),
        .target(
            name: "EngineTools",
            dependencies: ["PotooBuildHost", "PotooInterface", "PotooNxnative", "PotooParts", .product(name: "Subprocess", package: "swift-subprocess")],
            swiftSettings: concurrency
        ),
        .target(name: "NXNativeBuild", dependencies: ["EngineTools", "PotooBuildHost", "PotooConsole", "PotooInterface", "PotooNxnative", "PotooParts"], swiftSettings: concurrency),
        .target(name: "MacNativeBuild", dependencies: ["EngineTools", "PotooBuildHost", "PotooConsole", "PotooInterface", "PotooMacNative", "PotooNxnative", "PotooParts"], swiftSettings: concurrency),
        .target(name: "S2ArmBuild", dependencies: ["EngineTools", "PotooBuildHost", "PotooConsole", "PotooInterface", "PotooNxnative", "PotooParts", "PotooS2Arm"], swiftSettings: concurrency),
        .target(name: "PotooPSP", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooPPSSPP", dependencies: ["PotooGameApps", "PotooInProcess", "PotooInterface", "PotooKeeping", "PotooParts", "PotooPSP"], swiftSettings: concurrency),
        .testTarget(name: "PotooPPSSPPTests", dependencies: ["EngineStandIns", "PotooGameApps", "PotooInterface", "PotooLoopback", "PotooKeeping", "PotooNxnative", "PotooParts", "PotooPSP", "PotooPPSSPP", "PotooTestSupport"], swiftSettings: concurrency),
        .testTarget(name: "PotooPSPTests", dependencies: ["PotooFakes", "PotooInterface", "PotooPSP"], swiftSettings: concurrency),
        .target(name: "PSPBuild", dependencies: ["EngineTools", "PotooBuildHost", "PotooInterface", "PotooParts", "PotooPSP"], swiftSettings: concurrency),
        .testTarget(name: "PSPBuildTests", dependencies: ["EngineTools", "PSPBuild", "PotooBuildHost", "PotooInterface", "PotooParts", "PotooPSP"], swiftSettings: concurrency),
        .target(name: "PotooPC", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooTribesPad", dependencies: ["PotooGameApps", "PotooInterface", "PotooKeeping"], swiftSettings: concurrency),
        .testTarget(name: "PotooTribesPadTests", dependencies: ["EngineStandIns", "PotooGameApps", "PotooInterface", "PotooKeeping", "PotooPC", "PotooTestSupport", "PotooTribesPad"], swiftSettings: concurrency),
        .target(name: "TribesPadBuild", dependencies: ["EngineTools", "PotooBuildHost", "PotooInterface", "PotooPC", "PotooParts", "PotooTribesPad"], swiftSettings: concurrency),
        .testTarget(name: "TribesPadBuildTests", dependencies: ["EngineTools", "PotooBuildHost", "PotooInterface", "PotooPC", "PotooParts", "PotooTribesPad", "TribesPadBuild"], swiftSettings: concurrency),
        .target(
            name: "PotooBuildClient",
            dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow")],
            swiftSettings: concurrency
        ),
        .target(
            name: "PotooHostBurrow",
            dependencies: ["PotooBuildHost", "PotooBurrow", "PotooInterface", .product(name: "BurrowCore", package: "burrow")],
            swiftSettings: concurrency
        ),
        .target(
            name: "NX2PotooCommands",
            dependencies: ["EngineTools", "MacNativeBuild", "NXNativeBuild", "PSPBuild", "S2ArmBuild", "TribesPadBuild", "PotooBuildHost", "PotooCable", "PotooHostBurrow", "PotooBuildFolder", "PotooBurrow", "PotooInterface", "PotooSystem", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowAssembly", package: "burrow"), .product(name: "ArgumentParser", package: "swift-argument-parser")],
            swiftSettings: concurrency
        ),
        .executableTarget(name: "nx2potoo", dependencies: ["NX2PotooCommands"], swiftSettings: concurrency),
        .target(name: "PotooAppModel", dependencies: ["PotooBell", "PotooInterface", "PotooSettings", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: appLayer),
        .target(name: "PotooMacHost", dependencies: ["PotooAppModel", "PotooBurrow", "PotooInterface", "PotooSystem", .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .target(name: "PotooSystem", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooSystemTests", dependencies: ["PotooTestSupport", "PotooSystem", "PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooUpdates", dependencies: ["PotooInterface", "PotooSigning", .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS]))], swiftSettings: concurrency),
        .testTarget(name: "PotooUpdatesTests", dependencies: ["PotooUpdates"], swiftSettings: concurrency),
        .target(name: "PotooVoice", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowVoice", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooVoiceTests", dependencies: ["PotooVoice", "PotooBurrow", "PotooInterface", "PotooTestSupport", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowVoice", package: "burrow")], swiftSettings: concurrency),
        .target(name: "PotooTestWorld", dependencies: ["PotooAppModel", "PotooBell", "PotooBurrow", "PotooInterface", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")], swiftSettings: appLayer),
        .target(
            name: "PotooAssembly",
            dependencies: ["PotooBell", "PotooBuildClient", "PotooAppModel", "PotooSystem", "PotooLibrary", "PotooInstall", "PotooPlay", "PotooSaves", "PotooSettings", "PotooICloud", "PotooSaveSync", "PotooVoice", "PotooWorkshop", .target(name: "PotooMacHost", condition: .when(platforms: [.macOS])), "PotooPlayers", "PotooRooms", "PotooBurrow", "PotooBuildFolder", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowAssembly", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: appLayer
        ),
        .binaryTarget(name: "PPSSPP", url: "https://github.com/potoo-app/ppsspp/releases/download/potoo-1/PPSSPP.xcframework.zip", checksum: "f347281bf9914e66951d2382b9bc98799a42fc6a39b3e93dec5fadbdd0da236b"),
        linkedEngines("PotooEnginesOpen", code: [.inTheApp, .downloaded], prepared: [.onTheDevice, .onABuildHost]),
        linkedEngines("PotooEnginesStore", code: [.inTheApp], prepared: [.onTheDevice]) { $0.writesCode != .always },
        .testTarget(name: "PotooEnginesStoreTests", dependencies: ["PotooEnginesStore", "PotooFakes", "PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooInterfaceTests", dependencies: ["PotooFakes", "PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooFakesTests", dependencies: ["PotooTestSupport", "PotooFakes"], swiftSettings: concurrency),
        .target(name: "PotooBuildFolder", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooBuildFolderTests", dependencies: ["PotooBuildFolder", "PotooInterface"], swiftSettings: concurrency),
        .testTarget(
            name: "PotooBuildClientTests",
            dependencies: ["PotooTestSupport", "PotooBuildClient", "PotooBurrow", "PotooInterface", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")],
            swiftSettings: concurrency
        ),
        .testTarget(name: "PotooBurrowTests", dependencies: ["PotooTestSupport", "PotooBurrow", "PotooInterface", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooHostBurrowTests", dependencies: ["PotooTestSupport", "PotooHostBurrow", "PotooBuildHost", "PotooBurrow", "PotooInterface", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooBuildHostTests", dependencies: ["PotooTestSupport", "EngineTools", "NX2PotooCommands", "PotooBuildHost", "PotooConsole", "PotooHostBurrow", "PotooBurrow", "PotooInterface", "PotooSystem", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .target(name: "PotooCable", dependencies: ["PotooInterface", .product(name: "Subprocess", package: "swift-subprocess")], swiftSettings: concurrency),
        .testTarget(name: "PotooCableTests", dependencies: ["PotooTestSupport", "PotooCable", "PotooBuildHost", "PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "EngineToolsTests", dependencies: ["EngineTools", "PotooBuildHost", "PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "MacNativeBuildTests", dependencies: ["EngineTools", "MacNativeBuild", "PotooBuildHost", "PotooInterface", "PotooMacNative", "PotooKeeping", "PotooNxnative", "PotooParts", "PotooTestSupport"], swiftSettings: concurrency),
        .testTarget(name: "S2ArmBuildTests", dependencies: ["EngineTools", "PotooBuildHost", "PotooConsole", "PotooInterface", "PotooKeeping", "PotooNxnative", "PotooParts", "S2ArmBuild"], swiftSettings: concurrency),
        .testTarget(name: "NXNativeBuildTests", dependencies: ["EngineTools", "NXNativeBuild", "PotooBuildHost", "PotooConsole", "PotooInterface", "PotooKeeping", "PotooNxnative", "PotooParts", "PotooTestSupport"], swiftSettings: concurrency),
        .testTarget(
            name: "PotooInstallTests",
            dependencies: ["PotooBurrow", "PotooTestSupport", "PotooInstall", "PotooLibrary", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")],
            swiftSettings: concurrency
        ),
        .testTarget(
            name: "PotooLibraryTests",
            dependencies: ["PotooBurrow", "PotooTestSupport", "PotooLibrary", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")],
            swiftSettings: concurrency
        ),
        .target(
            name: "PotooRoomServer",
            dependencies: ["PotooInterface", "PotooLoopback", .product(name: "RoomServerKit", package: "nxroomserver", condition: .when(platforms: [.macOS, .iOS]))],
            swiftSettings: concurrency
        ),
        .testTarget(name: "PotooRoomServerTests", dependencies: ["PotooRoomServer", "PotooInterface"], swiftSettings: concurrency),
        .target(name: "PotooRooms", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooRoomsTests", dependencies: ["PotooBurrow", "PotooTestSupport", "PotooRooms", "PotooAppModel", "PotooFakes", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .target(name: "PotooSettings", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .target(name: "PotooConvert", dependencies: ["PotooInterface", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .executableTarget(name: "potoo-convert", dependencies: ["PotooConvert", "PotooAssembly", "PotooEnginesOpen", "PotooInterface", "PotooNxnative", "PotooSigning"], swiftSettings: concurrency),
        .testTarget(name: "PotooConvertTests", dependencies: ["PotooConvert", "PotooFakes"], resources: [.copy("Fixtures")], swiftSettings: concurrency),
        .target(name: "PotooSaves", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooSavesTests", dependencies: ["PotooTestSupport", "PotooSaves", "PotooPlay", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .target(name: "PotooWorkshop", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: concurrency),
        .testTarget(name: "PotooWorkshopTests", dependencies: ["PotooTestSupport", "PotooWorkshop", "PotooBurrow", "PotooConsole", "PotooFakes", "PotooInterface", .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow"), .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: concurrency),
        .target(name: "PotooSaveSync", dependencies: ["PotooInterface"], swiftSettings: concurrency),
        .testTarget(name: "PotooSaveSyncTests", dependencies: ["PotooSaveSync", "PotooTestSupport"], swiftSettings: concurrency),
        .target(name: "PotooICloud", dependencies: ["PotooInterface", "PotooSaveSync"], swiftSettings: concurrency),
        .target(name: "PotooConsole", dependencies: ["PotooInterface", .product(name: "Crypto", package: "swift-crypto"), .product(name: "CryptoExtras", package: "swift-crypto")], swiftSettings: concurrency),
        .testTarget(name: "PotooConsoleTests", dependencies: ["PotooConsole", "PotooFakes", "PotooInterface", .product(name: "Crypto", package: "swift-crypto")], swiftSettings: concurrency),
        .target(name: "PotooPlayers", dependencies: ["PotooInterface", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooPlayersTests", dependencies: ["PotooPlayers", "PotooInterface", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooICloudTests", dependencies: ["PotooICloud"], swiftSettings: concurrency),
        .target(name: "PotooPlay", dependencies: ["PotooInterface", "PotooBurrow", .product(name: "BurrowCore", package: "burrow"), .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooPlayTests", dependencies: ["PotooBurrow", "PotooTestSupport", "PotooPlay", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooSettingsTests", dependencies: ["PotooBurrow", "PotooTestSupport", "PotooSettings", "PotooFakes", .product(name: "BurrowFake", package: "burrow"), .product(name: "BurrowCore", package: "burrow")], swiftSettings: concurrency),
        .target(name: "NxnativeVlanEngine", path: "Tests/NxnativeVlanEngine", exclude: ["vendor"]),
        .testTarget(name: "PotooNxnativeTests", dependencies: ["EngineStandIns", "PotooTestSupport", "PotooICloud", "PotooSaveSync", "PotooKeeping", "PotooNxnative", "PotooParts", "PotooLoopback", "NxnativeVlanEngine", .product(name: "ZIPFoundation", package: "ZIPFoundation")], swiftSettings: concurrency),
        .target(name: "EngineStandIns", dependencies: ["PotooBuildHost", "PotooGameApps", "PotooICloud", "PotooInterface", "PotooMacNative", "PotooKeeping", "PotooNxnative", "PotooParts", "PotooPSP", "PotooPPSSPP", "PotooS2Arm", "PotooSaveSync", "PotooTribesPad"], path: "Tests/EngineStandIns", swiftSettings: concurrency),
        .executableTarget(name: "session-stand-in", dependencies: ["EngineStandIns", "PotooSessionProgram"], path: "Tests/SessionStandIn", swiftSettings: concurrency),
        .testTarget(name: "PotooEnginesTests", dependencies: ["EngineStandIns", "session-stand-in", "PotooFakes", "PotooICloud", "PotooSaveSync", "PotooInterface", "PotooKeeping", "PotooNxnative", "PotooSaves", "PotooTestSupport", .product(name: "GRDB", package: "GRDB.swift")], swiftSettings: concurrency),
        .testTarget(name: "PotooMacNativeTests", dependencies: ["EngineStandIns", "PotooTestSupport", "PotooBuildHost", "PotooGameApps", "PotooMacNative", "PotooKeeping", "PotooNxnative"], swiftSettings: concurrency),
        .testTarget(name: "PotooS2ArmTests", dependencies: ["EngineStandIns", "PotooInterface", "PotooS2Arm"], swiftSettings: concurrency),
        .testTarget(name: "PotooAssemblyTests", dependencies: ["PotooTestSupport", "PotooAssembly", "PotooEnginesOpen", "PotooFakes", "PotooInterface", "PotooBurrow", "PotooBuildClient", "PotooBuildFolder", "PotooInstall", "PotooLibrary", .product(name: "GRDB", package: "GRDB.swift"), .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: concurrency),
        .testTarget(name: "PotooAppModelTests", dependencies: ["PotooTestSupport", "PotooAppModel", "PotooBell", "PotooWorkshop", "PotooConsole", "PotooSettings", "PotooBurrow", "PotooTestWorld", "PotooFakes", .product(name: "Crypto", package: "swift-crypto"), .product(name: "BurrowCore", package: "burrow"), .product(name: "BurrowFake", package: "burrow")], swiftSettings: appLayer),
    ]
)
