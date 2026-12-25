import Foundation
import PotooBuildFolder
import PotooInterface
import Testing

struct FolderBuildClientTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "build-folder-\(UUID().uuidString)")
    private let device = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "applegpu_g17p")

    private func stored(_ text: String) throws -> Chunk {
        let data = Data(text.utf8)
        let digest = Digest.sha256(of: data)
        let file = root.appending(path: "host/\(digest.rawValue.dropFirst(7))")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return Chunk(role: .code, digest: digest, size: Int64(data.count))
    }

    private func source(_ digest: Digest) throws(Reason) -> URL {
        root.appending(path: "host/\(digest.rawValue.dropFirst(7))")
    }

    private func manifest(update: Digest? = nil, commit: String = "c1") -> BuildManifest {
        BuildManifest(title: "0100000000001000", engine: "nxnative", engineCommit: commit, target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "sha256:base", update: update)
    }

    private func catalog() -> HostCatalog {
        HostCatalog(
            games: [
                HostGame(title: "0100000000001000", name: "Tiles", base: "sha256:base", versions: [HostGame.Version(update: "sha256:v1", number: 65_536, engines: ["nxnative": [.iPhone, .iPad, .mac]]), HostGame.Version(update: "sha256:v2", number: 131_072, engines: ["nxnative": [.iPhone, .iPad, .mac]])]),
                HostGame(title: "0100000000002000", name: "Not exported", base: "sha256:other", versions: []),
            ],
            engines: [EngineOffer(traits: EngineTraits(engine: "nxnative", name: "nxnative", targets: DeviceClass.allCases.map { EngineTarget(device: $0, minimumOS: OSVersion(26)) }, buildsOn: [.macOS]), versions: [EngineVersion(name: "0.9", commit: "c0"), EngineVersion(name: "1.0", commit: "c1")], current: "c0")], published: Date()
        )
    }

    private func export(_ manifest: BuildManifest, code: String, pipeline: String? = nil) throws -> (BuildFolder.Build, BuildFolder) {
        let chunk = try stored(code)
        var archives: [Chunk] = []
        if let pipeline {
            var archive = try stored(pipeline)
            archive.role = .pipelines
            archive.variant = device.gpuArchitecture
            archives.append(archive)
        }
        let artifact = ArtifactManifest(engine: "nxnative", engineCommit: manifest.engineCommit, title: manifest.title, gameBuild: "g", buildKey: .sha256(of: Data(code.utf8)), chunks: [chunk])
        let build = BuildFolder.Build(manifest: manifest, artifact: artifact, pipelines: archives)
        let folder = BuildFolder(url: root.appending(path: "Builds/Desk"))
        try folder.add(build, host: "Desk", catalog: catalog(), source: source)
        return (build, folder)
    }

    @Test func aDeviceInstallsFromAnExportedFolderAndResumesAfterARestart() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (build, _) = try export(manifest(update: "sha256:v2"), code: "framework", pipeline: "archive")
        let state = root.appending(path: "requests.json")
        let client = try FolderBuildClient(folder: root.appending(path: "Builds"), state: state)

        let hosts = await client.hosts()
        #expect(hosts.map(\.name) == ["Desk"])
        let host = try #require(hosts.first)
        guard case .buildFolder(let name, let bytes) = host.origin else { Issue.record("not a build folder"); return }
        #expect(name == "Desk")
        #expect(bytes > 0)
        let catalog = try #require(await client.catalog(of: host.id))
        #expect(catalog.games.map(\.name) == ["Tiles"])
        #expect(catalog.games.first?.versions.map(\.number) == [131_072])
        #expect(catalog.engines.map(\.versions) == [[EngineVersion(name: "1.0", commit: "c1")]])
        #expect(catalog.engines.first?.current == "c1")
        #expect(catalog.engines.first?.traits.targets.map(\.device) == [.iPhone, .iPad])

        let request = BuildRequest(manifest: manifest(update: "sha256:v2"), device: device)
        try await client.submit(request, to: host.id, attachments: [])
        var answers: [BuildUpdate] = []
        for await update in client.updates(of: request, from: host.id) { answers.append(update) }
        #expect(answers == [.finished(.built(build.artifact))])

        let chunk = build.artifact.chunks[0]
        let destination = root.appending(path: "installs/partial/chunk")
        try await client.fetch(chunk, of: request.id, to: destination) { _ in }
        #expect(try await client.verify(chunk, of: request.id, at: destination))
        try Data("damaged".utf8).write(to: destination)
        #expect(try await client.verify(chunk, of: request.id, at: destination) == false)

        let restarted = try FolderBuildClient(folder: root.appending(path: "Builds"), state: state)
        var pipelines: [PipelineUpdate] = []
        for await update in restarted.pipelineUpdates() {
            pipelines.append(update)
            break
        }
        #expect(pipelines == [.ready(request: request.id, chunk: build.pipelines[0])])
        var resumed: [BuildUpdate] = []
        for await update in restarted.updates(of: request, from: host.id) { resumed.append(update) }
        #expect(resumed == answers)
    }

    @Test func aRequestTheFolderCantAnswerFailsAndANewerCommitReplacesOlderBuilds() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try export(manifest(update: "sha256:v1"), code: "old")
        let (newer, folder) = try export(manifest(update: "sha256:v2", commit: "c2"), code: "new")
        let index = try folder.read()
        #expect(index.builds == [newer])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.chunks.path).filter { !$0.hasPrefix(".") }.count == 1)

        let client = try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))
        let host = try #require(await client.hosts().first)
        let request = BuildRequest(manifest: manifest(update: "sha256:v1", commit: "c2"), device: device)
        try await client.submit(request, to: host.id, attachments: [])
        var answers: [BuildUpdate] = []
        for await update in client.updates(of: request, from: host.id) { answers.append(update) }
        guard case .finished(.failed(_, _, let reason)) = answers.first else {
            Issue.record("expected a failure, got \(answers)")
            return
        }
        #expect(reason.code == Reason.notFound.code)
        await #expect(throws: Reason.unknownHost) {
            try await client.submit(request, to: "build-folder:missing", attachments: [])
        }
    }

    @Test func requestsThatCantBeReadAreSetAsideAndNewOnesWork() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (build, _) = try export(manifest(), code: "framework")
        let state = root.appending(path: "requests.json"), folder = root.appending(path: "Builds")
        try Data("{\"cut sh".utf8).write(to: state)
        let client = try FolderBuildClient(folder: folder, state: state)
        #expect(try Data(contentsOf: state.appendingPathExtension("unreadable")) == Data("{\"cut sh".utf8))
        let host = try #require(await client.hosts().first)
        let request = BuildRequest(manifest: manifest(), device: device)
        try await client.submit(request, to: host.id, attachments: [])
        var answers: [BuildUpdate] = []
        for await update in try FolderBuildClient(folder: folder, state: state).updates(of: request, from: host.id) { answers.append(update) }
        #expect(answers == [.finished(.built(build.artifact))])
    }

    @Test func aRequestWhoseRecordWasLostIsAskedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (build, folder) = try export(manifest(), code: "framework")
        let state = root.appending(path: "requests.json"), builds = root.appending(path: "Builds")
        let host = try #require(await FolderBuildClient(folder: builds, state: state).hosts().first)
        let request = BuildRequest(manifest: manifest(), device: device)
        let client = try FolderBuildClient(folder: builds, state: state)
        var answers: [BuildUpdate] = []
        for await update in client.updates(of: request, from: host.id) { answers.append(update) }
        #expect(answers == [.finished(.built(build.artifact))])
        try await client.fetch(build.artifact.chunks[0], of: request.id, to: root.appending(path: "installs/chunk")) { _ in }

        try FileManager.default.removeItem(at: folder.url)
        try FileManager.default.removeItem(at: state)
        answers = []
        for await update in try FolderBuildClient(folder: builds, state: state).updates(of: request, from: host.id) { answers.append(update) }
        #expect(answers == [.finished(.failed(step: "build folder", logTail: [], reason: .unknownHost))])
    }

    @Test func removingABuildFolderDeletesItAndItIsAHostNoMore() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, folder) = try export(manifest(update: "sha256:v2"), code: "framework")
        let client = try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))
        let host = try #require(await client.hosts().first)
        let changes = client.changes()
        try await client.removeBuildFolder(host.id)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(await client.hosts().isEmpty)
        #expect(await client.catalog(of: host.id) == nil)
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() == .hosts)
        await #expect(throws: Reason.unknownHost) { try await client.removeBuildFolder(host.id) }
    }
}
