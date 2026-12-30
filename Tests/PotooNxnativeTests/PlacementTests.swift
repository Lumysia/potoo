import EngineStandIns
import Foundation
import PotooInterface
import PotooParts
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct PlacementTests {
    private func tar(_ members: [String], from folder: URL, to archive: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["tar", "--format", "ustar", "-cf", archive.path] + members
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func chunksAreLaidOutAsTheEngineLoadsThem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-place-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("source/Game.app", isDirectory: true)
        let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: macOS.appendingPathComponent("nxnative"))
        try Data("engine DM_SAVE_SYNC_USERS\0".utf8).write(to: macOS.appendingPathComponent("dmhost"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macOS.appendingPathComponent("nxnative").path)
        try FileManager.default.createSymbolicLink(atPath: bundle.appendingPathComponent("Contents/Current").path, withDestinationPath: "MacOS")
        let chunks = root.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        try tar(["Contents"], from: bundle, to: chunks.appendingPathComponent("code"))
        try Data("romfs".utf8).write(to: chunks.appendingPathComponent("romfs"))
        try Data("g17".utf8).write(to: chunks.appendingPathComponent("pso"))
        let artifact = PartList(entries: [
            .init(path: "Game.app", chunk: "code", form: .archive),
            .init(path: "data/romfs.img", chunk: "romfs", form: .file),
            .init(path: "pipelines/g17p.pso", chunk: "pso", form: .file, variant: "g17p"),
            .init(path: "pipelines/g16p.pso", chunk: "other-gpu", form: .file, variant: "g16p"),
        ])
        let manifest = ArtifactManifest(engine: .nxnative, engineCommit: "4660126b", title: "0100000000010000", gameBuild: "b1", buildKey: "k", chunks: [], engineData: try artifact.engineData())
        let files: [Digest: URL] = ["code": chunks.appendingPathComponent("code"), "romfs": chunks.appendingPathComponent("romfs"), "pso": chunks.appendingPathComponent("pso")]
        for file in files.values { try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path) }
        let build = InstalledBuild(request: "r1", artifact: manifest, files: files, folder: root.appendingPathComponent("placed", isDirectory: true))
        try await NxnativeRuntime(saves: KeptSaves(places: EngineFolders(root: root.appendingPathComponent("engine"), caches: root.appendingPathComponent("caches", isDirectory: true)))).place(build)
        let layout = GameLayout(folder: build.folder)
        #expect(FileManager.default.isExecutableFile(atPath: layout.launcher.path))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: layout.app.appendingPathComponent("Contents/Current").path) == "MacOS")
        #expect(try String(contentsOf: layout.romfs, encoding: .utf8) == "romfs")
        let pipelines = try #require(layout.pipelineArchive)
        #expect(pipelines.lastPathComponent == "pipelines")
        #expect(try FileManager.default.contentsOfDirectory(atPath: pipelines.path) == ["g17p.pso"])
        let runtime = NxnativeRuntime(saves: KeptSaves(places: EngineFolders(root: root.appendingPathComponent("engine"), caches: root.appendingPathComponent("caches", isDirectory: true))))
        let mac = DeviceInfo(id: "mac-1", deviceClass: .mac, os: OSVersion(26, 6), gpuArchitecture: "g17p")
        let phone = DeviceInfo(id: "phone-1", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "g17p")
        #expect(await runtime.launchBlocker(of: build, on: mac) == nil)
        #expect(await runtime.launchBlocker(of: build, on: phone)?.code == Reason.notInstalled.code)
        try Data("an engine from before".utf8).write(to: layout.code)
        #expect(await runtime.launchBlocker(of: build, on: mac) == .engineTooOld)
        try Data("engine DM_SAVE_SYNC_USERS\0".utf8).write(to: layout.code)
        #expect(await runtime.launchBlocker(of: build, on: DeviceInfo(id: "old", deviceClass: .mac, os: OSVersion(15), gpuArchitecture: "g15")) != nil)
        #expect(await runtime.capabilities(of: build, on: mac).contains(.cloudSaves))
        #expect(await !runtime.capabilities(of: build, on: mac).contains(.hdr))
        let placed = try FileManager.default.attributesOfItem(atPath: layout.romfs.path)
        let stored = try FileManager.default.attributesOfItem(atPath: chunks.appendingPathComponent("romfs").path)
        #expect(placed[.systemFileNumber] as? Int == stored[.systemFileNumber] as? Int)
        #expect(placed[.referenceCount] as? Int == 2)
        #expect(placed[.posixPermissions] as? Int == 0o444)
        #expect(try String(contentsOf: chunks.appendingPathComponent("romfs"), encoding: .utf8) == "romfs")
        #expect(await runtime.sharesStore(build))
        try FileManager.default.removeItem(at: layout.romfs)
        try FileManager.default.copyItem(at: chunks.appendingPathComponent("romfs"), to: layout.romfs)
        #expect(await !runtime.sharesStore(build))
        try FileManager.default.removeItem(at: layout.romfs)
        #expect(await !runtime.sharesStore(build))
    }

    @Test func aPipelineArchiveThatJoinedTheBuildLaterBecomesItsPipelinesFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-place-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("source/DmGame.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try Data("code".utf8).write(to: framework.appendingPathComponent("DmGame"))
        let folder = root.appendingPathComponent("source/pipelines", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("bases".utf8).write(to: folder.appendingPathComponent("applegpu_g17p.mtl4a"))
        try Data("chain\tc1\n".utf8).write(to: folder.appendingPathComponent("prebuilt.tsv"))
        let chunks = root.appendingPathComponent("chunks", isDirectory: true)
        try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        try tar(["DmGame"], from: framework, to: chunks.appendingPathComponent("code"))
        try tar(["applegpu_g17p.mtl4a", "prebuilt.tsv"], from: folder, to: chunks.appendingPathComponent("late"))
        let artifact = PartList(entries: [.init(path: "DmGame.framework", chunk: "code", form: .archive)])
        let manifest = ArtifactManifest(engine: .nxnative, engineCommit: "4660126b", title: "0100000000010000", gameBuild: "b1", buildKey: "k", chunks: [Chunk(role: .code, digest: "code", size: 4)], engineData: try artifact.engineData())
        let files: [Digest: URL] = ["code": chunks.appendingPathComponent("code"), "late": chunks.appendingPathComponent("late")]
        let build = InstalledBuild(request: "r1", artifact: manifest, files: files, folder: root.appendingPathComponent("placed", isDirectory: true), joined: [Chunk(role: .pipelines, digest: "late", size: 9, variant: "applegpu_g17p")])
        try await NxnativeRuntime(saves: KeptSaves(places: EngineFolders(root: root.appendingPathComponent("engine"), caches: root.appendingPathComponent("caches", isDirectory: true)))).place(build)
        let pipelines = try #require(GameLayout(folder: build.folder).pipelineArchive)
        #expect(try FileManager.default.contentsOfDirectory(atPath: pipelines.path).sorted() == ["applegpu_g17p.mtl4a", "prebuilt.tsv"])
    }

    @Test func pathsStayInsideTheFolder() throws {
        let root = URL(fileURLWithPath: "/placed", isDirectory: true)
        for path in ["/etc/passwd", "data/../../escape", "./data", ""] {
            #expect(throws: Reason.self, "\(path)") { try RelativePath.resolve(path, in: root) }
        }
        #expect(try RelativePath.resolve("data/romfs.img", in: root).path == "/placed/data/romfs.img")
    }
}
