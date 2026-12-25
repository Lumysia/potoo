import BurrowCore
import Foundation
@testable import PotooAssembly
import PotooBuildClient
import PotooBuildFolder
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BuildClientsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "build-clients-\(UUID().uuidString)")
    private let device = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "applegpu_g17p")

    private func clients() throws -> BuildClients {
        BuildClients(folders: try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))) {
            BurrowBuildClient(roots: [:]) { _ in AsyncStream { $0.finish() } }
        }
    }

    @Test func aFolderAnswersARequestItNoLongerRemembers() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = BuildTarget(platform: .iOS, minimumOS: OSVersion(26))
        let manifest = BuildManifest(title: "0100000000001000", engine: "nxnative", engineCommit: "c1", target: target, base: "base", update: nil)
        let artifact = ArtifactManifest(engine: "nxnative", engineCommit: "c1", title: manifest.title, gameBuild: "g", buildKey: "k", chunks: [])
        let folder = BuildFolder(url: root.appending(path: "Builds/Desk"))
        let catalog = HostCatalog(games: [HostGame(title: manifest.title, name: "Tiles", base: "base", versions: [])], engines: [EngineOffer(traits: EngineTraits(engine: "nxnative", name: "nxnative", targets: [EngineTarget(device: .iPhone, minimumOS: OSVersion(26))], buildsOn: [.macOS]), versions: [EngineVersion(name: "1.0", commit: "c1")], current: "c1")], published: Date())
        try folder.add(BuildFolder.Build(manifest: manifest, artifact: artifact, pipelines: []), host: "Desk", catalog: catalog) { digest throws(Reason) in throw .notFound }
        let request = BuildRequest(manifest: manifest, device: device)
        let host = try #require(await clients().hosts().first).id
        try await clients().submit(request, to: host, attachments: [])
        try FileManager.default.removeItem(at: root.appending(path: "requests.json"))

        var answers: [BuildUpdate] = []
        for await update in try clients().updates(of: request, from: host) { answers.append(update) }
        #expect(answers == [.finished(.built(artifact))])

        try FileManager.default.removeItem(at: folder.url)
        answers = []
        for await update in try clients().updates(of: request, from: host) { answers.append(update) }
        #expect(answers == [.finished(.failed(step: "build folder", logTail: [], reason: .unknownHost))])
        await #expect(throws: Reason.unknownHost) {
            try await clients().submit(request, to: host, attachments: [])
        }
    }
}
