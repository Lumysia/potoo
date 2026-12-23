import Foundation
import PotooInterface

/// The build client for builds a host exported into folders (`BuildFolder`): every folder inside
/// `folder` is a host whose catalog is what it holds. A request is answered from the folder at
/// once, chunks are cloned out of it, and its pipeline archive for this device's GPU arrives with
/// the answer. Requests are kept in `state`, so an app that restarts resumes them by id.
public actor FolderBuildClient: BuildServiceClient {
    struct Asked: Codable, Sendable {
        var host: PersonID
        var request: BuildRequest
    }

    static let hostPrefix = "build-folder:"

    private let folder: URL
    private let state: URL
    private var asked: [BuildRequestID: Asked]
    private let pipelines = ReplayLog<PipelineUpdate>()
    private let hub = EventHub<BuildClientChange>()

    public init(folder: URL, state: URL) throws(Reason) {
        self.folder = folder
        self.state = state
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        asked = Self.requests(in: state)
        for (id, entry) in asked.sorted(by: { $0.key < $1.key }) {
            if let update = Self.pipeline(for: id, entry, in: Self.buildFolder(entry.host, in: folder)) {
                pipelines.append(update)
            }
        }
    }

    /// The requests kept in `state`. One that can't be read is set aside: what it held is only
    /// asked again, and no reason to keep the app from opening.
    private static func requests(in state: URL) -> [BuildRequestID: Asked] {
        guard let data = FileManager.default.contents(atPath: state.path) else { return [:] }
        do throws(Reason) {
            return try Wire.decode([BuildRequestID: Asked].self, from: data)
        } catch {
            Log("build-folder").problem("phase=read-requests reason=\(error.logged)")
            let aside = state.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: state, to: aside)
            return [:]
        }
    }

    public func hosts() async -> [BuildHost] {
        folders().compactMap { buildFolder in
            guard let index = try? buildFolder.read() else { return nil }
            let catalog = index.catalog
            let status = HostStatus(engine: catalog.engine, engineCommit: catalog.engineCommit, targets: catalog.targets, freeBytes: 0)
            return BuildHost(id: Self.host(of: buildFolder), name: index.host, status: status, origin: .buildFolder(name: buildFolder.url.lastPathComponent, bytes: buildFolder.bytes))
        }
    }

    public func catalog(of host: PersonID) async -> HostCatalog? {
        guard let buildFolder = Self.buildFolder(host, in: folder) else { return nil }
        return try? buildFolder.read().catalog
    }

    public func submit(_ request: BuildRequest, to host: PersonID, attachments: [URL]) async throws(Reason) {
        guard let buildFolder = Self.buildFolder(host, in: folder), buildFolder.exists else { throw .unknownHost }
        guard attachments.isEmpty else { throw Reason.unsupported.with(["attachments": "\(attachments.count)"]) }
        guard asked[request.id] == nil else { return }
        let entry = Asked(host: host, request: request)
        asked[request.id] = entry
        try save()
        if let update = Self.pipeline(for: request.id, entry, in: buildFolder) {
            pipelines.append(update)
        }
    }

    public func cancel(_ request: BuildRequestID) async throws(Reason) {
        guard asked.removeValue(forKey: request) != nil else { return }
        try save()
    }

    public nonisolated func updates(of request: BuildRequestID) -> AsyncStream<BuildUpdate> {
        AsyncStream { continuation in
            let task = Task {
                if let result = await self.result(of: request) {
                    continuation.yield(.finished(result))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        pipelines.stream()
    }

    public func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        guard let entry = asked[request], let buildFolder = Self.buildFolder(entry.host, in: folder) else { throw .notFound }
        let source = try buildFolder.chunk(chunk.digest)
        guard FileManager.default.fileExists(atPath: source.path) else { throw Reason.notFound.with(["chunk": chunk.digest.rawValue]) }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw Reason(error)
        }
        progress(TransferProgress(downloaded: chunk.size, toDownload: chunk.size))
    }

    public func allowRelay(for request: BuildRequestID) async {}

    public func fetchCover(_ cover: CoverImage, from host: PersonID, to destination: URL) async throws(Reason) {
        guard let buildFolder = Self.buildFolder(host, in: folder) else { throw .notFound }
        let source = try buildFolder.chunk(cover.digest)
        guard FileManager.default.fileExists(atPath: source.path) else { throw Reason.notFound.with(["cover": cover.digest.rawValue]) }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw Reason(error)
        }
    }

    public func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        return try Digest.sha256(ofFile: file) == chunk.digest
    }

    public func reportHeld(_ chunks: HeldChunks, to host: PersonID) async throws(Reason) {}

    public nonisolated func changes() -> AsyncStream<BuildClientChange> {
        hub.subscribe()
    }

    public func removeBuildFolder(_ host: PersonID) async throws(Reason) {
        guard let buildFolder = Self.buildFolder(host, in: folder), FileManager.default.fileExists(atPath: buildFolder.url.path) else { throw .unknownHost }
        do {
            try FileManager.default.removeItem(at: buildFolder.url)
        } catch {
            throw Reason(error)
        }
        let before = asked.count
        asked = asked.filter { $0.value.host != host }
        if asked.count != before { try save() }
        hub.send(.hosts)
    }

    private func result(of request: BuildRequestID) -> BuildFinished.Result? {
        guard let entry = asked[request] else { return nil }
        guard let index = try? Self.buildFolder(entry.host, in: folder)?.read() else {
            return .failed(step: "build folder", logTail: [], reason: .unknownHost)
        }
        guard let build = index.build(for: entry.request.manifest) else {
            return .failed(step: "build folder", logTail: [], reason: Reason.notFound.with(["title": entry.request.manifest.title.rawValue]))
        }
        return .built(build.artifact)
    }

    private func folders() -> [BuildFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map { BuildFolder(url: folder.appending(path: $0, directoryHint: .isDirectory)) }.filter(\.exists)
    }

    private func save() throws(Reason) {
        do {
            try Wire.encode(asked).write(to: state, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private static func host(of buildFolder: BuildFolder) -> PersonID {
        PersonID(hostPrefix + buildFolder.url.lastPathComponent)
    }

    private static func buildFolder(_ host: PersonID, in folder: URL) -> BuildFolder? {
        guard host.rawValue.hasPrefix(hostPrefix) else { return nil }
        let name = String(host.rawValue.dropFirst(hostPrefix.count))
        guard !name.isEmpty, !name.contains("/"), name != "..", name != "." else { return nil }
        return BuildFolder(url: folder.appending(path: name, directoryHint: .isDirectory))
    }

    private static func pipeline(for id: BuildRequestID, _ entry: Asked, in buildFolder: BuildFolder?) -> PipelineUpdate? {
        guard let build = try? buildFolder?.read().build(for: entry.request.manifest) else { return nil }
        return build.pipeline(for: entry.request.device.gpuArchitecture).map { .ready(request: id, chunk: $0) }
    }
}
