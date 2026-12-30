import Foundation
import PotooInterface
import PotooParts
import PotooPSP
import PotooTestSupport
import Testing
@testable import PotooPPSSPP

@Suite(.timeLimit(.minutes(1))) struct PSPPreparerTests {
    /// Reads files whose text is what the engine would say of them.
    private struct Reader: PSPFileReader {
        func read(_ file: URL, art: URL) async throws(Reason) -> PSPFile {
            guard let said = FileManager.default.contents(atPath: file.path) else { throw .notFound }
            return try PSPFile(said: said)
        }

        func unpack(_ file: URL, to folder: URL) async throws(Reason) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let isPacked = try PSPFile(said: Data(contentsOf: file)).isPacked
                try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(isPacked ? "EBOOT.PBP" : file.lastPathComponent))
            } catch {
                throw Reason(error)
            }
        }
    }

    private static let title: TitleID = "PSP-ULUS10041"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("psp-files-\(UUID().uuidString)", isDirectory: true)
    private let preparer = PSPPreparer(Reader(), version: "1.0")

    private func file(_ name: String, _ kind: String, version: String, titled: String = "Lantern Valley", packed: Bool = false) throws -> PickedFile {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(name)
        try Data(#"{"kind":"\#(kind)","packed":\#(packed),"icon":false,"DISC_ID":"ULUS10041","TITLE":"\#(titled)","APP_VER":"\#(version)"}"#.utf8).write(to: file)
        return PickedFile(url: file, digest: try Digest.sha256(ofFile: file))
    }

    private func prepare(_ files: [PickedFile], onto installed: InstalledBuild? = nil) async throws -> PreparedGame {
        try await preparer.prepare(files, onto: installed, in: root.appendingPathComponent(UUID().uuidString, isDirectory: true).made())
    }

    /// The game as the app has it once it is installed.
    private func installed(_ game: PreparedGame) throws -> InstalledBuild {
        var parts: [(part: PreparedPart, chunk: Chunk)] = [], files: [Digest: URL] = [:]
        for part in game.parts {
            switch part.source {
            case .installed(let chunk): parts.append((part, chunk))
            case .file(let file):
                let chunk = Chunk(role: part.role, digest: try Digest.sha256(ofFile: file), size: 1)
                parts.append((part, chunk))
                files[chunk.digest] = file
            }
        }
        let artifact = ArtifactManifest(engine: .ppsspp, engineCommit: preparer.offer.current, title: game.title, gameBuild: game.gameBuild, buildKey: "key", chunks: parts.map(\.chunk), engineData: try preparer.engineData(for: parts))
        let version = HostGame.Version(update: game.update, number: game.version, display: game.displayVersion, engines: [:])
        return InstalledBuild(request: "request", artifact: artifact, files: files, folder: root.appendingPathComponent("install", isDirectory: true), contents: BuildContents(update: game.update, version: version, addOns: game.addOns))
    }

    @Test func aDiscIsAGameOfItsOwn() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let disc = try file("game.CSO", "disc", version: "1.00")
        #expect(try await preparer.title(of: disc.url) == Self.title)
        let game = try await prepare([disc])
        #expect(game.title == Self.title && game.gameBuild == "ULUS10041-1.00" && game.base == disc.digest && game.version == 100)
        #expect(game.name.values == ["en-US": "Lantern Valley"])
        #expect(game.parts == [PreparedPart(source: .file(disc.url), path: "game.cso")])

        let build = try installed(game)
        try PartList(engineData: build.artifact.engineData).lay(build, in: build.folder)
        #expect(FileManager.default.fileExists(atPath: build.folder.appendingPathComponent("game.cso").path))
    }

    @Test func laterFilesJoinTheGame() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try file("first.pkg", "addon", version: "1.00", titled: "Lanterns")
        let before = try installed(try await prepare([try file("game.iso", "disc", version: "1.00"), first]))
        let second = try file("second.pkg", "addon", version: "1.00", titled: "Boats"), update = try file("update.pkg", "update", version: "01.02")
        let game = try await prepare([first, second, update], onto: before)

        #expect(game.base == nil && game.update == update.digest && game.gameBuild == "ULUS10041-1.02" && game.version == 102 && game.displayVersion == "1.02")
        #expect(game.addOns.map(\.digest) == [first.digest, second.digest])
        #expect(game.parts.map(\.path) == ["game.iso", "addons/0", "update", "addons/1"])
        let kept = game.parts.prefix(2).map(\.source)
        #expect(kept == before.artifact.chunks.map { .installed($0) })

        let again = try await prepare([try file("better.chd", "disc", version: "1.00")], onto: try installed(game))
        #expect(again.gameBuild == "ULUS10041-1.02" && again.update == update.digest)
        #expect(again.parts.map(\.path) == ["addons/0", "update", "addons/1", "game.chd"])
    }

    @Test func aWholeGameInAPackageIsTakenOutOfIt() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bought = try file("bought.pkg", "package", version: "1.00", packed: true)
        let game = try await prepare([bought])
        #expect(game.base == bought.digest && game.gameBuild == "ULUS10041-1.00")
        #expect(game.parts.map(\.path) == ["game.pbp"] && game.parts.map(\.isArchive) == [false])
    }

    @Test func anUpdateAloneNeedsItsGame() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let update = try file("update.pkg", "update", version: "01.02")
        await #expect(throws: Reason.gameFileNeedsGame.with(["file": "update.pkg"])) { try await prepare([update]) }
    }

    @Test func filesAreNotReadWhileAGameRuns() async throws {
        let turns = PSPEngineTurns()
        await turns.play()
        await #expect(throws: Reason.gameRunning) { try await turns.read { () async throws(Reason) in } }
        turns.rest()
        try await turns.read { () async throws(Reason) in }
    }
}

private extension URL {
    func made() throws -> URL {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
        return self
    }
}
