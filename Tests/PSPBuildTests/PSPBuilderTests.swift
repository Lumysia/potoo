import EngineReleases
import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooParts
import PotooPSP
@testable import PSPBuild
import Testing

struct PSPBuilderTests {
    private static let disc = #"{"kind": "disc", "DISC_ID": "ULJS00001", "TITLE": "ランタン", "CATEGORY": "UG", "DISC_VERSION": "1.02", "titles": {"1": "Lantern\nLights", "40": "?"}, "icon": true, "picture": true}"#
    private static let packed = #"{"kind": "package", "packed": true, "DISC_ID": "NPUH10001", "TITLE": "Lantern", "CATEGORY": "EG", "DISC_VERSION": "1.01", "icon": false}"#

    private static func homebrew(_ title: String) -> String {
        #"{"kind": "package", "DISC_ID": "UCJS10041", "TITLE": "\#(title)", "CATEGORY": "MG", "DISC_VERSION": "1.00", "titles": {}, "icon": false, "picture": false}"#
    }

    @Test func aDiscIsDescribedByTheEnginesOwnReader() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let game = try #require(try await engine.describe([engine.file("a.iso", Self.disc)]).first ?? nil)
        #expect(game.title == "PSP-ULJS00001" && game.kind == .base && game.version == 102 && game.displayVersion == "1.02")
        #expect(game.names == ["ja": "ランタン", "en-US": "Lantern Lights"])
        let cover = try #require(game.covers?["ja"])
        #expect(FileManager.default.fileExists(atPath: cover.path))
        #expect(game.banner.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test(arguments: ["-9223372036854775808.0", "9223372036854775807.99", "1", "../../1.00", "1.-1", ""])
    func aVersionNobodyCanReadIsTheFirst(version: String) async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let says = #"{"kind": "disc", "DISC_ID": "ULUS00001", "TITLE": "Lantern", "DISC_VERSION": "\#(version)", "icon": false}"#
        let game = try #require(try await engine.describe([engine.file("a.iso", says)]).first ?? nil)
        #expect(game.version == 100 && game.displayVersion == "1.00")
    }

    @Test(arguments: [("Lantern", ["en-US": "Lantern Lights"]), (" ", ["en-US": "Lantern Lights"])])
    func aNameInItsLanguageWinsOverThePlainOne(plain: String, names: [String: String]) async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let says = #"{"kind": "disc", "DISC_ID": "ULUS00001", "TITLE": "\#(plain)", "titles": {"1": "Lantern Lights"}, "icon": false}"#
        #expect(try await engine.describe([engine.file("a.iso", says)]).first??.names == names)
    }

    @Test func twoHomebrewGamesWithTheSameDiscIDAreTwoGames() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let found = try await engine.describe([engine.file("a.pbp", Self.homebrew("Lantern")), engine.file("b.pbp", Self.homebrew("Kite")), engine.file("c.pbp", Self.homebrew("Lantern"))])
        let titles = found.map { $0?.title }
        #expect(titles[0] != nil && titles[0] == titles[2] && titles[0] != titles[1])
        #expect(titles.allSatisfy { $0.map(GamePlatform.psp.has) == true })
        #expect(found[0]?.covers == [:])
    }

    @Test(arguments: [
        #"{"kind": "unknown", "icon": false}"#, #"{"kind": "video", "DISC_ID": "ULUS10041", "icon": false}"#, #"{"kind": "ps1", "DISC_ID": "SLUS00001", "icon": false}"#,
        #"{"kind": "update", "icon": false}"#, #"{"kind": "disc", "DISC_ID": "../..", "icon": false}"#,
        #"{"kind": "package", "DISC_ID": "ULJS00001", "CATEGORY": "PG", "APP_VER": "01.03", "icon": false}"#, #"{"kind": "package", "CATEGORY": "MG", "icon": false}"#,
    ]) func whatIsNoGameIsPassedOver(says: String) async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        #expect(try await engine.describe([engine.file("a.iso", says)]) == [nil])
    }

    @Test func aReaderThatFailsIsAskedAgainLater() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let file = try engine.file("a.iso", "damaged")
        await #expect(throws: Reason.self) { try await engine.describe([file]) }
    }

    @Test(arguments: [(Platform.macOS, "engine/PPSSPP.app/Contents/MacOS/PPSSPP", "for Mac"), (.iOS, "engine/PPSSPP.framework/PPSSPP", "for iPhone")])
    func aBuildIsTheGameBesideTheEngineOfItsSystem(platform: Platform, program: String, text: String) async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        _ = try engine.file("a.cso", Self.disc)
        let output = try await engine.builder.build(engine.job("PSP-ULJS00001", for: platform)) { _ in }
        #expect(output.gameBuild == "uljs00001-1.02")
        #expect(output.parts.map(\.role) == [.code, .code, .gameData])

        let pairs = output.parts.enumerated().map { (part: $1, chunk: Chunk(role: $1.role, digest: Digest("\($0)"), size: 1)) }
        let data = try engine.builder.engineData(for: pairs)
        let artifact = ArtifactManifest(engine: .ppsspp, engineCommit: FakeRelease.commit, title: "PSP-ULJS00001", gameBuild: output.gameBuild, buildKey: "key", chunks: pairs.map(\.chunk), engineData: data)
        let build = InstalledBuild(request: "request", artifact: artifact, files: Dictionary(uniqueKeysWithValues: pairs.map { ($0.chunk.digest, $0.part.file) }), folder: engine.root.appending(path: "laid"))
        try PartList(engineData: data).lay(build, in: build.folder)
        #expect(try String(contentsOf: build.folder.appending(path: program), encoding: .utf8) == text)
        #expect(try String(contentsOf: build.folder.appending(path: "game.cso"), encoding: .utf8) == Self.disc)
        #expect(FileManager.default.fileExists(atPath: build.folder.appending(path: "assets/font.zim").path))

        let next = await engine.builder.nextParts(after: artifact, at: "newer")
        #expect(next?.filter(\.isRemade).map(\.chunk.digest) == ["0", "1"])
    }

    private static func update(_ disc: String = "ULJS00001") -> String {
        #"{"kind": "update", "DISC_ID": "\#(disc)", "TITLE": "ランタン", "DISC_VERSION": "1.02", "APP_VER": "01.03", "icon": false}"#
    }

    private static let addon = #"{"kind": "addon", "DISC_ID": "ULJS00001", "TITLE": "Paper Kites", "icon": false}"#

    @Test func anUpdateAndAnAddOnBelongToTheirDisc() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let found = try await engine.describe([engine.file("u.pkg", Self.update()), engine.file("a.pkg", Self.addon)])
        let update = try #require(found[0]), addon = try #require(found[1])
        #expect(update.title == "PSP-ULJS00001" && update.kind == .update && update.version == 103 && update.displayVersion == "1.03")
        #expect(addon.title == "PSP-ULJS00001" && addon.kind == .dlc && addon.names == ["ja": "Paper Kites"])
        #expect(engine.builder.combines([.pspUpdate, .pspDisc, .pspUpdate], layered: false, at: FakeRelease.commit))
        #expect(!engine.builder.combines([.pspDisc, .pspPackage], layered: false, at: FakeRelease.commit))
    }

    @Test func aBuildBringsTheFilesOfItsUpdateAndAddOns() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        _ = try (engine.file("a.pkg", Self.addon), engine.file("b.iso", Self.disc), engine.file("c.pkg", Self.update()))
        let output = try await engine.builder.build(engine.job("PSP-ULJS00001", for: .iOS)) { _ in }
        #expect(output.gameBuild == "uljs00001-1.03")
        #expect(output.parts.map(\.path) == [PSPGame.framework, PSPGame.assets, "game.iso", "update", "addons/0"])
        #expect(output.parts.suffix(2).allSatisfy { $0.role == .gameData && $0.isArchive })
        let laid = engine.root.appending(path: "laid")
        try FileManager.default.createDirectory(at: laid, withIntermediateDirectories: true)
        try Ustar.extract(output.parts[3].file, into: laid)
        #expect(try String(contentsOf: laid.appending(path: "data/file"), encoding: .utf8) == Self.update())
    }

    @Test func aWholeGameInAPackageIsTakenOutOfIt() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let file = try engine.file("a.pkg", Self.packed)
        let game = try #require(try await engine.describe([file]).first ?? nil)
        #expect(game.title == "PSP-NPUH10001" && game.kind == .base && game.version == 101 && game.banner == nil)
        #expect(engine.builder.combines([file.format], layered: false, at: FakeRelease.commit))
        let output = try await engine.builder.build(engine.job(game.title, for: .iOS)) { _ in }
        #expect(output.parts.map(\.path) == [PSPGame.framework, PSPGame.assets, "game.pbp", PSPGame.beside])
        #expect(try String(contentsOf: output.parts[2].file, encoding: .utf8) == Self.packed)
    }

    @Test func anotherGamesUpdateIsRefused() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        _ = try (engine.file("b.iso", Self.disc), engine.file("c.pkg", Self.update("ULUS00001")))
        await #expect(throws: EngineFailure.self) { try await engine.builder.build(engine.job("PSP-ULJS00001", for: .iOS)) { _ in } }
    }

    @Test func eachFileOfHomebrewIsABuildOfItsOwn() async throws {
        let engine = try await FakeRelease()
        defer { engine.remove() }
        let title = try #require(try await engine.describe([engine.file("a.pbp", Self.homebrew("Lantern"))]).first??.title)
        let output = try await engine.builder.build(engine.job(title, for: .iOS)) { _ in }
        #expect(output.gameBuild == "00112233445566778899aabbccddeeff")
        let failure = await #expect(throws: EngineFailure.self) { try await engine.builder.build(engine.job("PSP-ULJS00001", for: .iOS)) { _ in } }
        #expect(failure?.reason.code == Reason.malformed.code)
    }

    @Test func theNewestReleaseWithTheEngineInItIsTaken() async throws {
        let commit = String(repeating: "ab", count: 20)
        let releases = GitHubReleases("org/psp") { url, _ in
            if url.hasSuffix("/commits/potoo-1") { return Data(commit.utf8) }
            return Data(#"""
            [{"tag_name": "potoo-2", "draft": false, "prerelease": false, "published_at": "2026-12-26T00:00:00Z", "assets": []},
             {"tag_name": "potoo-1", "draft": false, "prerelease": false, "published_at": "2026-12-25T00:00:00Z", "assets": [{"name": "potoo-ppsspp.tar.gz", "browser_download_url": "https://example.com/engine", "digest": "sha256:01"}]}]
            """#.utf8)
        }
        let found = try await PSPConfig.newest(of: releases)
        #expect(found == EngineRelease(version: EngineVersion(name: "potoo-1", commit: commit), app: Download(url: "https://example.com/engine", sha256: "sha256:01")))
        #expect(PSPConfig.released([found]).releases == [commit: Download(url: "https://example.com/engine", sha256: "sha256:01")])
    }
}
