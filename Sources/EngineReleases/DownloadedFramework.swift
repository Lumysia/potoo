import Foundation
import PotooInterface
import Synchronization
import ZIPFoundation

/// An engine's framework from its newest release, kept on this device and signed here. It is
/// downloaded when it is first needed; from then on a newer release takes its place by itself.
public final class DownloadedFramework: Sendable {
    public struct Source: Sendable {
        public var releases: GitHubReleases
        /// The `.xcframework` of a release, zipped.
        public var asset: String
        public var file: @Sendable (_ download: Download, _ target: URL) async throws(Reason) -> Void

        public init(releases: GitHubReleases, asset: String, file: @escaping @Sendable (_ download: Download, _ target: URL) async throws(Reason) -> Void = { download, target throws(Reason) in try await download.fetch(to: target) }) {
            self.releases = releases
            self.asset = asset
            self.file = file
        }
    }

    private struct Kept: Codable {
        var version: String
        var name: String
        var checked: Date
    }

    private static let isFresh: TimeInterval = 24 * 3600
    private static let note = "kept.json"

    private let folder: URL
    private let source: Source
    private let signer: any BundleSigner
    private let now: @Sendable () -> Date
    private let kept: Mutex<Kept?>
    private let turns = Turns<Everything>()

    /// `folder` is this framework's own. Versions a newer one replaced are deleted here and not
    /// before, because a game that still runs reads files of its version.
    public init(in folder: URL, from source: Source, signer: any BundleSigner, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.source = source
        self.signer = signer
        self.now = now
        var found = FileManager.default.contents(atPath: folder.appendingPathComponent(Self.note).path).flatMap { try? Wire.decode(Kept.self, from: $0) }
        if let known = found, !FileManager.default.fileExists(atPath: Self.place(of: known, in: folder).path) { found = nil }
        kept = Mutex(found)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != Self.note && name != found?.version {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    public var version: String { kept.withLock { $0?.version } ?? "" }

    /// Where it lies, or a place with nothing in it before the first download.
    public var framework: URL { kept.withLock { $0 }.map { Self.place(of: $0, in: folder) } ?? folder.appendingPathComponent("none", isDirectory: true) }

    private static func place(of kept: Kept, in folder: URL) -> URL {
        folder.appendingPathComponent(kept.version, isDirectory: true).appendingPathComponent(kept.name, isDirectory: true)
    }

    /// The framework, signed. Downloads it if there is none yet, and only once it could be signed.
    public func ready() async throws(Reason) -> URL {
        if let reason = signer.blocker(ofBundle: framework) { throw reason }
        let framework = try await turns.take(.everything) { () async throws(Reason) in
            if kept.withLock({ $0 }) == nil { try await takeNewest() }
            let framework = self.framework
            try signer.prepare(bundle: framework)
            return framework
        }
        Task { await renew() }
        return framework
    }

    /// Takes a newer release for the next game, if there is one. It looks once a day, and never
    /// before the framework was first needed.
    public func renew() async {
        await turns.take(.everything) {
            guard let known = kept.withLock({ $0 }), !(0..<Self.isFresh).contains(now().timeIntervalSince(known.checked)) else { return }
            await Log("engine-download").attempt("renew") { try await takeNewest() }
        }
    }

    private func takeNewest() async throws(Reason) {
        let (release, download) = try await source.releases.newest(with: source.asset)
        guard !release.tag.contains("/"), !release.tag.hasPrefix(".") else { throw Reason.malformed.with(["release": release.tag]) }
        if var known = kept.withLock({ $0 }), known.version == release.tag {
            known.checked = now()
            return try keep(known)
        }
        let work = folder.appendingPathComponent(".new-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try Self.excludeFromBackup(folder)
        } catch {
            throw Reason(error)
        }
        let file = work.appendingPathComponent(source.asset)
        try await source.file(download, file)
        guard try Digest.sha256(ofFile: file) == download.sha256 else { throw Reason.damagedFile.with(["file": source.asset]) }
        let framework = try await Self.unpack(file, in: work)
        try signer.prepare(bundle: framework)
        let known = Kept(version: release.tag, name: framework.lastPathComponent, checked: now()), target = Self.place(of: known, in: folder)
        do {
            try? FileManager.default.removeItem(at: target.deletingLastPathComponent())
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: framework, to: target)
        } catch {
            throw Reason(error)
        }
        try keep(known)
        Log("engine-download").note("version=\(release.tag)")
    }

    private func keep(_ known: Kept) throws(Reason) {
        do {
            try Wire.encode(known).write(to: folder.appendingPathComponent(Self.note), options: .atomic)
        } catch {
            throw Reason(error)
        }
        kept.withLock { $0 = known }
    }

    @concurrent private static func unpack(_ file: URL, in work: URL) async throws(Reason) -> URL {
        let folder = work.appendingPathComponent("unpacked", isDirectory: true)
        do {
            try FileManager.default.unzipItem(at: file, to: folder)
        } catch {
            throw Reason.damagedFile.with(["file": file.lastPathComponent])
        }
        return try FrameworkSlices(in: folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent, isDirectory: true)).fitting()
    }

    private static func excludeFromBackup(_ folder: URL) throws {
        #if canImport(Darwin)
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
    }
}

/// An `.xcframework`: the same framework once for each kind of device.
struct FrameworkSlices {
    private struct Contents: Decodable {
        struct Library: Decodable {
            var identifier: String
            var path: String
            var platform: String
            var variant: String?

            private enum CodingKeys: String, CodingKey {
                case identifier = "LibraryIdentifier", path = "LibraryPath", platform = "SupportedPlatform", variant = "SupportedPlatformVariant"
            }
        }

        var libraries: [Library]

        private enum CodingKeys: String, CodingKey { case libraries = "AvailableLibraries" }
    }

    private let folder: URL
    private let contents: Contents

    init(in folder: URL) throws(Reason) {
        self.folder = folder
        guard let list = FileManager.default.contents(atPath: folder.appendingPathComponent("Info.plist").path),
              let contents = try? PropertyListDecoder().decode(Contents.self, from: list) else { throw Reason.damagedFile.with(["missing": "frameworks"]) }
        self.contents = contents
    }

    /// The one for a device like this one.
    func fitting() throws(Reason) -> URL {
        #if targetEnvironment(simulator)
        let variant: String? = "simulator"
        #else
        let variant: String? = nil
        #endif
        guard let library = contents.libraries.first(where: { $0.platform == "ios" && $0.variant == variant }) else { throw Reason.unsupported.with(["missing": "framework"]) }
        return folder.appendingPathComponent(library.identifier, isDirectory: true).appendingPathComponent(library.path, isDirectory: true)
    }
}
