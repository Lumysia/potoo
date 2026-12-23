import Foundation
import PotooInterface

/// Finished builds a host exported into a plain folder, for a device that takes builds as files
/// (over a cable, Finder or the Files app) rather than from the host over Burrow. The index file
/// says what the folder holds; every chunk sits in `chunks/` under its SHA-256, which is also its
/// digest in the artifact, so a device checks each one the same way it checks a download.
public struct BuildFolder: Sendable {
    public struct Index: Codable, Hashable, Sendable {
        /// The host's name, shown as the shelf the games are on.
        public var host: String
        /// The host's catalog, narrowed to what the folder holds.
        public var catalog: HostCatalog
        public var builds: [Build]

        public init(host: String, catalog: HostCatalog, builds: [Build]) {
            self.host = host
            self.catalog = catalog
            self.builds = builds
        }

        /// The build a device's request asks for, if the folder holds it.
        public func build(for manifest: BuildManifest) -> Build? {
            builds.first { $0.manifest == manifest }
        }
    }

    public struct Build: Codable, Hashable, Sendable {
        public var manifest: BuildManifest
        public var artifact: ArtifactManifest
        /// Pipeline archives made for this build, one per GPU architecture (the chunk's variant).
        public var pipelines: [Chunk]

        public init(manifest: BuildManifest, artifact: ArtifactManifest, pipelines: [Chunk]) {
            self.manifest = manifest
            self.artifact = artifact
            self.pipelines = pipelines
        }

        /// The archive for a GPU architecture, if one was exported.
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

    /// What the folder's files take on disk.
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

    /// Adds a build, replacing one for the same manifest. The catalog keeps only the games,
    /// versions and DLC some build in the folder was made from, under the newest build's engine
    /// commit; builds of an older commit leave, since no device could ask for them any more.
    /// `source` gives the file of each chunk and cover image to clone in; files no build or kept
    /// game names are removed.
    public func add(_ build: Build, host: String, catalog: HostCatalog, source: (Digest) throws(Reason) -> URL) throws(Reason) {
        var builds = exists ? try read().builds : []
        builds.removeAll { $0.manifest == build.manifest || $0.manifest.engineCommit != build.manifest.engineCommit }
        builds.append(build)
        do {
            try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        let narrowed = Self.narrow(catalog, to: builds, engineCommit: build.manifest.engineCommit)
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

    static func narrow(_ catalog: HostCatalog, to builds: [Build], engineCommit: String) -> HostCatalog {
        var narrowed = catalog
        narrowed.engineCommit = engineCommit
        narrowed.targets = Array(Set(builds.map(\.manifest.target))).sorted { "\($0)" < "\($1)" }
        narrowed.games = catalog.games.compactMap { game in
            let held = builds.filter { $0.manifest.title == game.title && $0.manifest.base == game.base }
            let made = held.map(\.manifest)
            guard !made.isEmpty else { return nil }
            var game = game
            game.versions = game.versions.filter { version in made.contains { $0.update == version.update } }
            game.dlc = game.dlc.filter { content in made.contains { $0.dlc.contains(content.digest) } }
            game.next = held.map { build in
                let manifest = build.manifest
                return NextBuild(after: build.artifact, platform: manifest.target.platform, sources: Set([manifest.base] + manifest.dlc + [manifest.update].compactMap(\.self)))
            }
            return game
        }
        return narrowed
    }
}
