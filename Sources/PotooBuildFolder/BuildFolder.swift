import Foundation
import PotooInterface

public struct BuildFolder: Sendable {
    public struct Index: Codable, Hashable, Sendable {
        public var host: String
        public var catalog: HostCatalog
        public var builds: [Build]

        public init(host: String, catalog: HostCatalog, builds: [Build]) {
            self.host = host
            self.catalog = catalog
            self.builds = builds
        }

        public func build(for manifest: BuildManifest) -> Build? {
            builds.first { $0.manifest == manifest }
        }
    }

    public struct Build: Codable, Hashable, Sendable {
        public var manifest: BuildManifest
        public var artifact: ArtifactManifest
        public var pipelines: [Chunk]

        public init(manifest: BuildManifest, artifact: ArtifactManifest, pipelines: [Chunk]) {
            self.manifest = manifest
            self.artifact = artifact
            self.pipelines = pipelines
        }

        public func pipeline(for architecture: String) -> Chunk? {
            pipelines.first { $0.variant == nil || $0.variant == architecture }
        }

        var chunks: [Chunk] { artifact.chunks + pipelines }
    }

    public static let indexName = "build-folder.json"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var index: URL { url.appending(path: Self.indexName) }
    public var chunks: URL { url.appending(path: "chunks", directoryHint: .isDirectory) }

    public func chunk(_ digest: Digest) throws(Reason) -> URL {
        let prefix = "sha256:"
        let hex = digest.rawValue.dropFirst(prefix.count)
        guard digest.rawValue.hasPrefix(prefix), hex.count == 64, hex.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw Reason.malformed.with(["digest": digest.rawValue])
        }
        return chunks.appending(path: String(hex))
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: index.path) }

    public var bytes: Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            guard let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    public func read() throws(Reason) -> Index {
        guard let data = FileManager.default.contents(atPath: index.path) else { throw Reason.notFound.with(["file": index.path]) }
        return try Wire.decode(Index.self, from: data)
    }

    /// Builds made with another engine version leave: a folder offers only the one it was last given.
    public func add(_ build: Build, host: String, catalog: HostCatalog, source: (Digest) throws(Reason) -> URL) throws(Reason) {
        var builds = exists ? try read().builds : []
        builds.removeAll { $0.manifest == build.manifest || $0.manifest.builtWith != build.manifest.builtWith }
        builds.append(build)
        do {
            try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        let narrowed = try Self.narrow(catalog, to: builds, madeWith: build.manifest.builtWith)
        let images = narrowed.games.flatMap(\.images).map(\.digest)
        for digest in build.chunks.map(\.digest) + images {
            let target = try self.chunk(digest)
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            let staging = chunks.appending(path: ".incoming-\(UUID().uuidString)")
            do {
                try FileManager.default.copyItem(at: try source(digest), to: staging)
                try FileManager.default.moveItem(at: staging, to: target)
            } catch {
                try? FileManager.default.removeItem(at: staging)
                throw Reason(error)
            }
        }
        let kept = Set(try (builds.flatMap(\.chunks).map(\.digest) + images).map { digest throws(Reason) in try self.chunk(digest).lastPathComponent })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: chunks.path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: chunks.appending(path: name))
        }
        let index = Index(host: host, catalog: narrowed, builds: builds)
        do {
            try Wire.encode(index).write(to: self.index, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    static func narrow(_ catalog: HostCatalog, to builds: [Build], madeWith made: BuildEngine) throws(Reason) -> HostCatalog {
        guard var offer = catalog.engines.first(where: { $0.id == made.engine }) else { throw Reason.unknownEngine.with(["engine": made.engine.rawValue]) }
        let targets = Set(builds.map(\.manifest.target))
        offer.traits.targets = offer.traits.targets.filter { targets.contains($0.build) }
        offer.versions = [EngineVersion(name: catalog.engines.versionName(of: made), commit: made.commit)]
        offer.current = made.commit
        var narrowed = catalog
        narrowed.engines = [offer]
        narrowed.games = catalog.games.compactMap { game in
            let held = builds.filter { $0.manifest.title == game.title && $0.manifest.base == game.base }
            let manifests = held.map(\.manifest)
            guard !manifests.isEmpty else { return nil }
            var game = game
            game.versions = game.versions.compactMap { version in
                let platforms = manifests.filter { $0.update == version.update }.map(\.target.platform)
                guard !platforms.isEmpty else { return nil }
                var version = version
                version.engines = [made.engine: offer.traits.targets.map(\.device).filter { platforms.contains($0.platform) }]
                return version
            }
            game.dlc = game.dlc.filter { content in manifests.contains { $0.dlc.contains(content.digest) } }
            game.next = held.map { build in
                let manifest = build.manifest
                return NextBuild(after: build.artifact, platform: manifest.target.platform, sources: Set([manifest.base] + manifest.dlc + [manifest.update].compactMap(\.self)))
            }
            return game
        }
        return narrowed
    }
}
