import Foundation
#if canImport(Glibc)
import Glibc
#endif
import PotooInterface

/// Nothing here is stored as an absolute path, since the root moves with every iOS app update. The
/// root may be on a drive that isn't connected, so every change first asks `available()`.
struct InstallFolder: Sendable {
    let root: URL
    let volumes: URL

    init(root: URL, volumes: URL = FolderPresence.volumes) {
        self.root = root
        self.volumes = volumes
    }

    var unavailable: Reason? {
        FolderPresence.of(root, volumes: volumes) == .disconnected ? Reason.gamesLocationDisconnected.with(["volume": volumeName]) : nil
    }

    func available() throws(Reason) {
        if let unavailable { throw unavailable }
        do {
            for folder in [chunks, partial, builds] where !FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Self.excludeFromBackup(root)
        } catch {
            throw Reason(error)
        }
    }

    var volumeName: String {
        FolderPresence.volumeName(of: root, volumes: volumes)
    }

    var chunks: URL { root.appending(path: "chunks", directoryHint: .isDirectory) }
    var partial: URL { root.appending(path: "partial", directoryHint: .isDirectory) }
    var builds: URL { root.appending(path: "builds", directoryHint: .isDirectory) }

    func chunk(_ digest: Digest) -> URL {
        chunks.appending(path: Self.fileName(digest.rawValue))
    }

    func download(_ digest: Digest) -> URL {
        downloadFolder(digest).appending(path: "chunk")
    }

    func startDownload(_ digest: Digest) throws(Reason) -> URL {
        try available()
        do {
            try FileManager.default.createDirectory(at: downloadFolder(digest), withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        return download(digest)
    }

    private func downloadFolder(_ digest: Digest) -> URL {
        partial.appending(path: Self.fileName(digest.rawValue), directoryHint: .isDirectory)
    }

    func downloadPath(_ digest: Digest) -> String {
        "partial/" + Self.fileName(digest.rawValue)
    }

    var cableWants: URL { root.appending(path: CableWantList.fileName) }

    func writeCableWants(_ list: CableWantList) throws(Reason) {
        try available()
        do {
            try JSONEncoder().encode(list).write(to: cableWants, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func build(_ request: BuildRequestID) -> URL {
        builds.appending(path: Self.fileName(request.rawValue), directoryHint: .isDirectory)
    }

    func placing(_ request: BuildRequestID) -> URL {
        partial.appending(path: "build-" + Self.fileName(request.rawValue), directoryHint: .isDirectory)
    }

    func has(_ digest: Digest) -> Bool {
        FileManager.default.fileExists(atPath: chunk(digest).path)
    }

    func hasBuild(_ request: BuildRequestID) -> Bool {
        FileManager.default.fileExists(atPath: build(request).path)
    }

    func keep(_ digest: Digest) throws(Reason) {
        try available()
        guard !has(digest) else {
            removeDownload(digest)
            return
        }
        do {
            try FileManager.default.moveItem(at: download(digest), to: chunk(digest))
        } catch {
            guard has(digest) else { throw Reason(error) }
        }
        removeDownload(digest)
    }

    func keepBuild(_ request: BuildRequestID) throws(Reason) {
        try FolderSwap.put(placing(request), at: build(request))
    }

    func installed(_ build: InstallRecord.Build, on device: DeviceInfo) -> InstalledBuild {
        InstalledBuild(
            request: build.request,
            artifact: build.artifact,
            files: Dictionary(uniqueKeysWithValues: build.chunks(for: device).map { ($0.digest, chunk($0.digest)) }),
            folder: self.build(build.request),
            joined: build.joined(for: device),
            contents: build.contents
        )
    }

    func size(of digests: Set<Digest>) -> Int64 {
        digests.reduce(0) { $0 + Self.size(of: chunk($1)) }
    }

    func missingBytes(of chunk: Chunk) -> Int64 {
        has(chunk.digest) ? 0 : max(0, chunk.size - Self.diskSize(of: downloadFolder(chunk.digest)))
    }

    /// A build's files are links to the stored chunks, so nothing writing into a build may ever
    /// change the store.
    func seal(_ files: some Sequence<URL>) throws(Reason) {
        do {
            for file in files where try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int != Self.sealed {
                try FileManager.default.setAttributes([.posixPermissions: Self.sealed], ofItemAtPath: file.path)
            }
        } catch {
            throw Reason(error)
        }
    }

    static let sealed = 0o444

    func remove(_ digest: Digest) {
        try? FileManager.default.removeItem(at: chunk(digest))
    }

    func removeDownload(_ digest: Digest) {
        try? FileManager.default.removeItem(at: downloadFolder(digest))
    }

    func removeBuild(_ request: BuildRequestID) {
        try? FileManager.default.removeItem(at: build(request))
        try? FileManager.default.removeItem(at: placing(request))
    }

    struct Protected: Sendable {
        var digests: Set<Digest> = []
        var requests: Set<BuildRequestID> = []

        mutating func formUnion(_ other: Protected) {
            digests.formUnion(other.digests)
            requests.formUnion(other.requests)
        }
    }

    @discardableResult
    func collect(keeping protected: Protected) -> Set<Digest> {
        guard (try? available()) != nil else { return [] }
        let before = Self.names(in: chunks)
        let digests = Set(protected.digests.map { Self.fileName($0.rawValue) })
        let requests = Set(protected.requests.map { Self.fileName($0.rawValue) })
        let keep = [
            (chunks, digests),
            (partial, digests.union(requests.map { "build-" + $0 })),
            (builds, requests),
        ]
        for (folder, names) in keep {
            for name in Self.names(in: folder) where !names.contains(name) {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            }
        }
        return Set(Set(before).subtracting(Self.names(in: chunks)).compactMap(Self.id(ofFile:)).map(Digest.init(rawValue:)))
    }

    /// The id's UTF-8 bytes in lowercase hex: any id fits, and two ids never meet on a case-
    /// insensitive volume.
    static func fileName(_ id: String) -> String {
        id.utf8.map { String(format: "%02x", $0) }.joined()
    }

    static func id(ofFile name: String) -> String? {
        let digits = Array(name.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }
        let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(decoding: digits[$0..<$0 + 2], as: UTF8.self), radix: 16) }
        return bytes.count * 2 == digits.count ? String(validating: bytes, as: UTF8.self) : nil
    }

    private static func names(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    static func size(of url: URL) -> Int64 {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return 0 }
        guard isFolder.boolValue else {
            return ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        return names(in: url).reduce(0) { $0 + size(of: url.appending(path: $1)) }
    }

    private static func diskSize(of url: URL) -> Int64 {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return 0 }
        let own = Int64(info.st_blocks) * 512
        guard info.st_mode & S_IFMT == S_IFDIR else { return own }
        return names(in: url).reduce(0) { $0 + diskSize(of: url.appending(path: $1)) }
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
