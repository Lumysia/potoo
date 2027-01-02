import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
import PotooParts
import PotooTestSupport
import Synchronization
import Testing

final class TestEngine: EngineBuilder {
    let traits: EngineTraits
    let packageFormats: Set<PackageFormat>
    let isUnmodified: Bool
    let needsConsoleKeys: Bool
    private let state = Mutex(State())

    struct State {
        var toolchainVersion = "1"
        var compilers: [String: Result<Compiler, Reason>] = [:]
        var ready: Set<String> = ["abc1234"]
        var unreachable: Set<String> = []
        var prepared: [String] = []
        var devices: [DeviceClass]?
        var builds: [EngineJob] = []
        var gate: CheckedContinuation<Void, Never>?
        var holding = false
        var failAt: String?
        var failure: Reason = .buildFailed
        var note: String?
        var pipelineRuns: [String] = []
        var pipelineGate: CheckedContinuation<Void, Never>?
        var holdingPipelines = false
        var failPipelines = false
        var makesPipelines = false
        var pipelineWorkFound: [Bool] = []
        var shopArt: [ArtKind: [TitleID: Data]] = [:]
        var shopOffline = false
        var shopAsks: [ArtKind: [TitleID]] = [:]
        var described: [String] = []
        var readings: [String: String] = [:]
        var remade: Set<ChunkRole>? = [.code]
        var combining: Set<String> = []
    }

    init(_ engine: EngineID = "test-engine", buildsOn: [HostSystem] = [.current], isUnmodified: Bool = false, needsConsoleKeys: Bool = false, packageFormats: Set<PackageFormat> = [.nsp, .xci, .nup]) {
        self.packageFormats = packageFormats
        self.isUnmodified = isUnmodified
        self.needsConsoleKeys = needsConsoleKeys
        traits = EngineTraits(engine: engine, name: "Test Engine", targets: DeviceClass.allCases.map { EngineTarget(device: $0, minimumOS: OSVersion(26)) }, buildsOn: buildsOn)
    }

    func isReady(_ commit: String) -> Bool { state.withLock { $0.ready.contains(commit) } }
    var prepared: [String] { state.withLock { $0.prepared } }
    func setReady(_ commits: Set<String>) { state.withLock { $0.ready = commits } }
    func setUnreachable(_ commits: Set<String>) { state.withLock { $0.unreachable = commits } }
    func setDevices(_ devices: [DeviceClass]) { state.withLock { $0.devices = devices } }

    func combineNups(at commits: Set<String>) { state.withLock { $0.combining = commits } }

    func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool {
        !packages.contains(.nup) || packages.count == 1 && !layered || state.withLock { $0.combining.contains(commit) }
    }

    func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass] {
        state.withLock { $0.devices } ?? traits.targets.map(\.device)
    }

    func prepare(_ commit: String) async throws(Reason) {
        let reached = state.withLock { state in
            state.prepared.append(commit)
            guard !state.unreachable.contains(commit) else { return false }
            state.ready.insert(commit)
            return true
        }
        guard reached else { throw Reason.engineVersionMissing.with(["commit": commit]) }
    }

    func remove(_ commit: String) async throws(Reason) {
        state.withLock { _ = $0.ready.remove(commit) }
    }

    func setRemade(_ roles: Set<ChunkRole>?) { state.withLock { $0.remade = roles } }

    func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]? {
        let remade = artifact.engineCommit == commit ? [] : state.withLock { $0.remade }
        return remade.map { NextBuild.parts(after: artifact, remade: $0) }
    }

    func read(_ content: String, as other: String) { state.withLock { $0.readings[content] = other } }
    var described: [String] { state.withLock { $0.described } }

    var builds: [EngineJob] { state.withLock { $0.builds } }
    func shopAsks(_ kind: ArtKind) -> [TitleID] { state.withLock { $0.shopAsks[kind] ?? [] } }
    func setShopArt(_ kind: ArtKind, _ data: Data, for title: TitleID) { state.withLock { $0.shopArt[kind, default: [:]][title] = data } }
    func setShopOffline(_ offline: Bool) { state.withLock { $0.shopOffline = offline } }

    func setToolchain(_ version: String) { state.withLock { $0.toolchainVersion = version } }
    func setCompiler(_ compiler: Result<Compiler, Reason>, at commit: String = "abc1234") {
        state.withLock { $0.compilers[commit] = compiler; $0.toolchainVersion = "\(compiler)" }
    }
    func isGame(_ application: URL) -> Bool { application.lastPathComponent == "Game.app" }
    func hold() { state.withLock { $0.holding = true } }
    func failNext(at step: String, with reason: Reason = .buildFailed) { state.withLock { $0.failAt = step; $0.failure = reason } }
    func noteNext(_ text: String) { state.withLock { $0.note = text } }

    func release() {
        let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.holding = false
            defer { state.gate = nil }
            return state.gate
        }
        gate?.resume()
    }

    var isHeld: Bool { state.withLock { $0.gate != nil } }
    var pipelinesStarted: [String] { state.withLock { $0.pipelineRuns } }
    var pipelineWorkFound: [Bool] { state.withLock { $0.pipelineWorkFound } }
    var isPipelineHeld: Bool { state.withLock { $0.pipelineGate != nil } }
    func holdPipelines() { state.withLock { $0.holdingPipelines = true } }
    func makePipelines() { state.withLock { $0.makesPipelines = true } }
    func failPipelines() { state.withLock { $0.failPipelines = true } }

    func releasePipelines() {
        let gate = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.holdingPipelines = false
            defer { state.pipelineGate = nil }
            return state.pipelineGate
        }
        gate?.resume()
    }

    func makesPipelines(_ artifact: ArtifactManifest) -> Bool {
        state.withLock { $0.makesPipelines }
    }

    func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        let kept = job.workFolder.appending(path: "archive-work-\(architecture)")
        state.withLock { $0.pipelineRuns.append(architecture); $0.pipelineWorkFound.append(FileManager.default.fileExists(atPath: kept.path)) }
        #expect(FileManager.default.fileExists(atPath: job.workFolder.appending(path: "unpacked").path))
        _ = FileManager.default.createFile(atPath: kept.path, contents: Data("batches".utf8))
        events(.stepStarted(name: "pipelines", index: 0, count: 1))
        if state.withLock({ $0.holdingPipelines }) {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in state.withLock { $0.pipelineGate = continuation } }
            } onCancel: {
                self.releasePipelines()
            }
        }
        if Task.isCancelled { throw EngineFailure(step: "pipelines", logTail: [], reason: .cancelled) }
        if state.withLock({ state in defer { state.failPipelines = false }; return state.failPipelines }) {
            _ = FileManager.default.createFile(atPath: job.workFolder.appending(path: "batches").path, contents: Data("half done".utf8))
            throw EngineFailure(step: "pipelines", logTail: ["metal-tt failed"], reason: .buildFailed)
        }
        try? FileManager.default.createDirectory(at: job.outputFolder, withIntermediateDirectories: true)
        let archive = job.outputFolder.appending(path: "\(architecture).mtl4a")
        _ = FileManager.default.createFile(atPath: archive.path, contents: Data("pipelines for \(architecture)".utf8))
        events(.stepEnded(StepOutcome(name: "pipelines", ok: true, summary: "made", elapsed: .seconds(3))))
        return EnginePart(role: .pipelines, variant: architecture, file: archive, path: "pipelines/\(architecture).mtl4a")
    }

    func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        Toolchain(["compiler": state.withLock { $0.toolchainVersion }], compiler: try await compiler(at: manifest.engineCommit))
    }

    func compiler(at commit: String) async throws(Reason) -> Compiler? {
        try state.withLock { $0.compilers[commit] }?.get()
    }

    static let unreadable = "unreadable"

    func describe(_ files: [PackageSource], at commit: String, control art: URL) async throws(Reason) -> [SourceDescription?] {
        state.withLock { $0.described += files.map(\.url.lastPathComponent) }
        return try files.enumerated().map { index, file throws(Reason) in
            let content = (try? String(contentsOf: file.url, encoding: .utf8)) ?? ""
            let text = state.withLock { $0.readings[content] } ?? content
            if text == Self.unreadable { throw Reason.damagedFile }
            let fields = text.split(separator: " ")
            guard fields.count >= 3, let kind = SourceDescription.Kind(rawValue: String(fields[1])), let version = Int64(fields[2]) else { return nil }
            var covers: [String: URL] = [:]
            var shown: String?
            var names: [String: String] = [:]
            for cover in fields.dropFirst(3) {
                let parts = cover.split(separator: "=")
                guard parts.count == 2 else { continue }
                if parts[0] == "shown" {
                    shown = String(parts[1])
                    continue
                }
                if parts[0].hasPrefix("name:") {
                    names[String(parts[0].dropFirst("name:".count))] = parts[1].replacingOccurrences(of: "_", with: " ")
                    continue
                }
                let image = art.appending(path: "\(index)/\(parts[0]).jpg")
                try? FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(parts[1].utf8).write(to: image)
                covers[String(parts[0])] = image
            }
            return SourceDescription(title: TitleID(String(fields[0])), kind: kind, version: version, covers: covers, displayVersion: shown, names: names, isLayered: fields.contains("layered"))
        }
    }

    func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        let (data, offline) = state.withLock { state in
            state.shopAsks[kind, default: []].append(title)
            return (state.shopArt[kind]?[title], state.shopOffline)
        }
        if offline { throw .offline }
        guard let data else { return false }
        do { try data.write(to: file) } catch { throw .unexpected }
        return true
    }

    func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        state.withLock { $0.builds.append(job) }
        events(.stepStarted(name: "unpack", index: 0, count: 2))
        let marker = job.workFolder.appending(path: "unpacked")
        let reused = FileManager.default.fileExists(atPath: marker.path)
        _ = FileManager.default.createFile(atPath: marker.path, contents: Data("unpacked".utf8))
        #expect(!FileManager.default.fileExists(atPath: job.outputFolder.path))
        try? FileManager.default.createDirectory(at: job.outputFolder, withIntermediateDirectories: false)
        let data = job.outputFolder.appending(path: "data.img")
        _ = FileManager.default.createFile(atPath: data.path, contents: Data("data of \(job.manifest.base)".utf8))
        events(.stepEnded(StepOutcome(name: "unpack", ok: true, summary: reused ? "reused" : "unpacked", elapsed: .seconds(1), reused: reused)))
        if state.withLock({ $0.holding }) {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in state.withLock { $0.gate = continuation } }
            } onCancel: {
                self.release()
            }
        }
        if Task.isCancelled { throw EngineFailure(step: "compile", logTail: [], reason: .cancelled) }
        events(.stepStarted(name: "compile", index: 1, count: 2))
        if let note = state.withLock({ state -> String? in defer { state.note = nil }; return state.note }) { events(.note(note)) }
        if let (step, reason) = state.withLock({ state -> (String, Reason)? in defer { state.failAt = nil }; return state.failAt.map { ($0, state.failure) } }) {
            throw EngineFailure(step: step, logTail: ["boom"], reason: reason)
        }
        let code = job.outputFolder.appending(path: "code")
        try? FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: code.appending(path: "binary").path, contents: Data("code \(job.manifest.engineCommit) \(job.manifest.codeMods)".utf8))
        events(.stepEnded(StepOutcome(name: "compile", ok: true, summary: "compiled", elapsed: .seconds(2), reused: false)))
        let archive = job.outputFolder.appending(path: "code.tar")
        do { try FolderArchive.write(code, to: archive) } catch { throw EngineFailure(step: "collect", logTail: [], reason: error) }
        let shaders = job.outputFolder.appending(path: "shaders.img")
        _ = FileManager.default.createFile(atPath: shaders.path, contents: Data("shaders of \(job.manifest.base)".utf8))
        return EngineOutput(gameBuild: "build-1", parts: [
            EnginePart(role: .gameData, file: data, path: "data.img"),
            EnginePart(role: .code, file: archive, path: "code", isArchive: true),
            EnginePart(role: .shaderLibrary, file: shaders, path: "shaders.img"),
        ])
    }

    func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        Data(parts.map { "\($0.part.path)=\($0.chunk.digest)" }.joined(separator: "\n").utf8)
    }
}

final class RecordingTransport: HostTransport {
    struct Delivery: Sendable {
        var kind: String
        var payload: Data
        var files: [URL]
        var person: PersonRef
    }

    private let state = Mutex<[Delivery]>([])
    private let failing = Mutex(false)
    private let prefix = Mutex("file:")

    var deliveries: [Delivery] { state.withLock { $0 } }
    func setFailing(_ fails: Bool) { failing.withLock { $0 = fails } }
    private let unreachable = Mutex<Set<PersonRef>>([])
    func setUnreachable(_ people: Set<PersonRef>) { unreachable.withLock { $0 = people } }
    func setPrefix(_ text: String) { prefix.withLock { $0 = text } }

    func deliver(kind: String, payload: Data, files: [URL], to person: PersonRef) async throws(Reason) {
        if failing.withLock({ $0 }) || unreachable.withLock({ $0.contains(person) }) { throw Reason.offline }
        state.withLock { $0.append(Delivery(kind: kind, payload: payload, files: files, person: person)) }
    }

    private let published = Mutex<[HostStatus]>([])
    var statuses: [HostStatus] { published.withLock { $0 } }

    func publish(_ status: HostStatus) async throws(Reason) {
        published.withLock { $0.append(status) }
    }

    func recognizes(_ file: Digest) -> Bool { file.rawValue.hasPrefix(prefix.withLock { $0 }) }

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest {
        #expect(try Digest.sha256(ofFile: file) == sha256)
        return Digest(prefix.withLock { $0 } + sha256.rawValue)
    }

    func messages<Kind: DataKind>(_ kind: Kind.Type) -> [Kind] {
        deliveries.filter { $0.kind == Kind.descriptor.name }.compactMap { try? Wire.decode(Kind.self, from: $0.payload) }
    }
}

struct HostFixture {
    private let temporary = TemporaryFolder("build-host")
    var root: URL { temporary.url }
    let engine = TestEngine()
    let transport = RecordingTransport()
    let host: BuildService

    init(pipelineArchives: Bool = true) throws {
        host = try BuildService(layout: HostLayout(root: temporary.url, home: temporary.url), engines: [Self.setup(engine)], transport: transport, pipelineArchives: pipelineArchives)
    }

    var setup: EngineSetup { Self.setup(engine) }

    static func setup(_ engine: TestEngine) -> EngineSetup { EngineSetup(builder: engine, versions: [EngineVersion(name: "1.0", commit: "abc1234")]) }

    func source(_ name: String, _ contents: String) async throws -> Digest {
        try await host.importSource(try original(name, contents))
    }

    func codeMod(_ name: String, _ contents: String) async throws -> Digest {
        try await host.importCodeMod(try original(name, contents))
    }

    func original(_ name: String, _ contents: String) throws -> URL {
        let folder = root.appending(path: "originals")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    func file(_ path: String, _ contents: String, in folder: URL) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
    }

    func manifest(title: TitleID = "0100000000010000", base: Digest, update: Digest? = nil, codeMods: [Digest] = [], engine: EngineID = "test-engine", engineCommit: String = "abc1234") -> BuildManifest {
        BuildManifest(title: title, engine: engine, engineCommit: engineCommit, target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: base, update: update, codeMods: codeMods)
    }

    func request(_ manifest: BuildManifest, device: String = "phone", architecture: String = "applegpu_g17p") -> BuildRequest {
        BuildRequest(manifest: manifest, device: DeviceInfo(id: DeviceRef(device), deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: architecture))
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}
