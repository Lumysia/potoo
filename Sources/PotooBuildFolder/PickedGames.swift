import Foundation
import PotooInterface

public actor PickedGames: DeviceHost, GameFiles {
    private struct Entry {
        let folder: BuildFolder
        let index: BuildFolder.Index
        var game: HostGame { index.catalog.games[0] }
        var build: BuildFolder.Build { index.builds[0] }
    }

    private static let step = "picked files"
    private static let requestName = "request"

    public nonisolated let fileEndings: Set<String>
    private let folder: URL
    private let preparers: [any GamePreparer]
    private let device: DeviceInfo
    private let installed: @Sendable (TitleID) async throws(Reason) -> InstalledBuild?
    private let hub = EventHub<BuildClientChange>()

    public init(folder: URL, preparers: [any GamePreparer], device: DeviceInfo, installed: @escaping @Sendable (TitleID) async throws(Reason) -> InstalledBuild?) {
        self.folder = folder
        self.preparers = preparers
        self.device = device
        self.installed = installed
        fileEndings = preparers.reduce(into: []) { $0.formUnion($1.fileEndings) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let left = folder.appending(path: name, directoryHint: .isDirectory)
            if Self.request(in: left) == nil { try? FileManager.default.removeItem(at: left) }
        }
    }

    public func add(_ files: [URL]) async throws(Reason) -> PersonRef {
        let (preparer, title) = try await preparer(of: files)
        var before = entries().first { $0.game.title == title }
        let current = try await installed(title)
        if current == nil || current?.artifact != before?.build.artifact { before = nil }
        var picked: [PickedFile] = []
        for file in files { picked.append(PickedFile(url: file, digest: try Digest.sha256(ofFile: file))) }

        let id = UUID().uuidString
        let made = folder.appending(path: ".making-\(id)", directoryHint: .isDirectory)
        try Self.create(made)
        defer { try? FileManager.default.removeItem(at: made) }
        let game = try await preparer.prepare(picked, onto: before == nil ? nil : current, in: made)
        guard game.title == title else { throw Reason.unexpected.with(["title": game.title.rawValue]) }
        let staged = BuildFolder(url: folder.appending(path: ".adding-\(id)", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: staged.url) }
        try write(game, by: preparer, from: picked, after: before, into: staged)
        let earlier = entries().filter { $0.game.title == title }
        do {
            try FileManager.default.moveItem(at: staged.url, to: folder.appending(path: id, directoryHint: .isDirectory))
        } catch {
            throw Reason(error)
        }
        for entry in earlier { try? FileManager.default.removeItem(at: entry.folder.url) }
        return .pickedFiles(id)
    }

    private func preparer(of files: [URL]) async throws(Reason) -> (any GamePreparer, TitleID) {
        guard let first = files.first else { throw .notFound }
        for preparer in preparers where files.allSatisfy({ preparer.fileEndings.contains($0.pathExtension.lowercased()) }) {
            guard let title = try await preparer.title(of: first) else { continue }
            for file in files.dropFirst() {
                guard let other = try await preparer.title(of: file) else { throw Reason.gameFileUnknown.with(["file": file.lastPathComponent]) }
                guard other == title else { throw Reason.gameFilesApart.with(["file": file.lastPathComponent]) }
            }
            return (preparer, title)
        }
        let unknown = files.first { !fileEndings.contains($0.pathExtension.lowercased()) } ?? first
        throw Reason.gameFileUnknown.with(["file": unknown.lastPathComponent])
    }

    private func write(_ game: PreparedGame, by preparer: any GamePreparer, from picked: [PickedFile], after before: Entry?, into target: BuildFolder) throws(Reason) {
        guard let base = game.base ?? before?.game.base else { throw Reason.unexpected.with(["missing": "base"]) }
        try Self.create(target.chunks)
        var parts: [(part: PreparedPart, chunk: Chunk)] = []
        for part in game.parts {
            switch part.source {
            case .installed(let chunk): parts.append((part, chunk))
            case .file(let file):
                let known = picked.first { $0.url == file }?.digest
                let digest = if let known { known } else { try Digest.sha256(ofFile: file) }
                parts.append((part, Chunk(role: part.role, digest: digest, size: try Self.keep(file, as: digest, in: target))))
            }
        }
        var covers: [String: CoverImage] = [:]
        for (language, file) in game.covers { covers[language] = try Self.keep(image: file, in: target) }
        if covers.isEmpty, let before {
            for (language, cover) in before.game.covers {
                covers[language] = try Self.keep(image: try before.folder.chunk(cover.digest), in: target)
            }
        }
        var banner: CoverImage?
        if let file = game.banner {
            banner = try Self.keep(image: file, in: target)
        } else if let before, let image = before.game.banner {
            banner = try Self.keep(image: try before.folder.chunk(image.digest), in: target)
        }
        let offer = preparer.offer
        let manifest = BuildManifest(title: game.title, engine: offer.id, engineCommit: offer.current, target: try offer.traits.target(for: device), base: base, update: game.update, dlc: game.addOns.map(\.digest))
        let artifact = ArtifactManifest(engine: offer.id, engineCommit: offer.current, title: game.title, gameBuild: game.gameBuild, buildKey: .sha256(of: try manifest.canonicalBytes()), chunks: parts.map(\.chunk), engineData: try preparer.engineData(for: parts))
        let version = HostGame.Version(update: game.update, number: game.version, display: game.displayVersion, engines: [offer.id: offer.traits.targets.map(\.device)])
        let name = game.name.values.isEmpty ? before?.game.name ?? game.name : game.name
        let listed = HostGame(title: game.title, name: name, base: base, versions: [version], dlc: game.addOns, covers: covers, banner: banner)
        let index = BuildFolder.Index(host: "", catalog: HostCatalog(games: [listed], engines: [offer], published: Date()), builds: [BuildFolder.Build(manifest: manifest, artifact: artifact, pipelines: [])])
        do {
            try Wire.encode(index).write(to: target.index, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private static func create(_ folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
    }

    private static func keep(image file: URL, in folder: BuildFolder) throws(Reason) -> CoverImage {
        let digest = try Digest.sha256(ofFile: file)
        return CoverImage(digest: digest, size: try keep(file, as: digest, in: folder))
    }

    private static func keep(_ file: URL, as digest: Digest, in folder: BuildFolder) throws(Reason) -> Int64 {
        let target = try folder.chunk(digest)
        do {
            if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.copyItem(at: file, to: target) }
            return (try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        } catch {
            throw Reason(error)
        }
    }

    private func entries() -> [Entry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().filter { !$0.hasPrefix(".") }.compactMap(entry)
    }

    private func entry(_ id: String) -> Entry? {
        guard UUID(uuidString: id) != nil else { return nil }
        let folder = BuildFolder(url: folder.appending(path: id, directoryHint: .isDirectory))
        guard let index = try? folder.read(), !index.catalog.games.isEmpty, !index.builds.isEmpty else { return nil }
        return Entry(folder: folder, index: index)
    }

    private func entry(of host: PersonRef) -> Entry? { host.pickedFilesID.flatMap(entry) }

    private func entry(of request: BuildRequestID) -> Entry? { entries().first { Self.request(in: $0.folder.url) == request } }

    private static func request(in folder: URL) -> BuildRequestID? {
        FileManager.default.contents(atPath: folder.appending(path: requestName).path).map { BuildRequestID(String(decoding: $0, as: UTF8.self)) }
    }

    private func ask(_ request: BuildRequestID, of entry: Entry) throws(Reason) {
        do {
            try Data(request.rawValue.utf8).write(to: entry.folder.url.appending(path: Self.requestName), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private func drop(_ chunks: [Digest], of entry: Entry) {
        let images = entry.game.images.map(\.digest)
        for chunk in chunks where !images.contains(chunk) {
            guard let file = try? entry.folder.chunk(chunk) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    public nonisolated func serves(_ host: PersonRef) -> Bool { host.isPickedFiles }

    public func hasAsked(_ request: BuildRequestID) -> Bool { entry(of: request) != nil }

    public func hosts() async -> [BuildHost] { [] }

    public func catalog(of host: PersonRef) async -> HostCatalog? { entry(of: host)?.index.catalog }

    public func submit(_ request: BuildRequest, to host: PersonRef, attachments: [URL]) async throws(Reason) {
        guard let entry = entry(of: host) else { throw .gameFileNeeded }
        guard attachments.isEmpty else { throw Reason.unsupported.with(["attachments": "\(attachments.count)"]) }
        try ask(request.id, of: entry)
    }

    public func cancel(_ request: BuildRequestID) async throws(Reason) {
        guard let entry = entry(of: request) else { return }
        drop(entry.build.artifact.chunks.map(\.digest), of: entry)
    }

    public nonisolated func updates(of request: BuildRequest, from host: PersonRef) -> AsyncStream<BuildUpdate> {
        AsyncStream { continuation in
            let task = Task {
                continuation.yield(.finished(await self.answer(request, from: host)))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func answer(_ request: BuildRequest, from host: PersonRef) -> BuildFinished.Result {
        guard let entry = entry(of: host), entry.build.manifest == request.manifest else { return .failed(step: Self.step, logTail: [], reason: .gameFileNeeded) }
        do throws(Reason) {
            try ask(request.id, of: entry)
            return .built(entry.build.artifact)
        } catch {
            return .failed(step: Self.step, logTail: [], reason: error)
        }
    }

    public nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> { AsyncStream { $0.finish() } }

    public func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        guard let entry = entry(of: request) else { throw .gameFileNeeded }
        try Self.copy(try entry.folder.chunk(chunk.digest), to: destination, missing: .gameFileNeeded)
        progress(TransferProgress(downloaded: chunk.size, toDownload: chunk.size))
    }

    public func fetchCover(_ cover: CoverImage, from host: PersonRef, to destination: URL) async throws(Reason) {
        guard let entry = entry(of: host) else { throw .notFound }
        try Self.copy(try entry.folder.chunk(cover.digest), to: destination, missing: .notFound)
    }

    private static func copy(_ source: URL, to destination: URL, missing: Reason) throws(Reason) {
        guard FileManager.default.fileExists(atPath: source.path) else { throw missing }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw Reason(error)
        }
    }

    public func verify(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async throws(Reason) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        return try Digest.sha256(ofFile: file) == chunk.digest
    }

    public func hold(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async {
        entry(of: request).map { drop([chunk.digest], of: $0) }
    }

    public func allowRelay(for request: BuildRequestID) async {}

    public func letGo(_ chunks: Set<Digest>) async {}

    public func reportHeld(_ chunks: HeldChunks, to host: PersonRef) async throws(Reason) {}

    public func removeBuildFolder(_ host: PersonRef) async throws(Reason) { throw .unknownHost }

    public nonisolated func changes() -> AsyncStream<BuildClientChange> { hub.subscribe() }
}
