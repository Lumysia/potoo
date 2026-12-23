import Foundation
#if canImport(Glibc)
import Glibc
#endif
import PotooInterface

/// Everything installed lives under one root, kept out of backups because every byte of it can
/// be fetched again: verified chunks by digest, downloads in progress (each in a folder of its
/// own, which the transport may fill with its partial files), and the folder each build is laid
/// out in. Chunks never change once verified, so current and fallback builds share the
/// ones they have in common, and switching builds touches no file. Nothing here is stored as an
/// absolute path: the root moves with every iOS app update.
///
/// The root may be on a drive that isn't connected. Then nothing is created, written, deleted or
/// collected there: every change first asks `available()`, which is the one check.
struct InstallFolder: Sendable {
    let root: URL
    let volumes: URL

    init(root: URL, volumes: URL = FolderPresence.volumes) {
        self.root = root
        self.volumes = volumes
    }

    /// Why nothing may change in the folder now: its drive isn't connected.
    var unavailable: Reason? {
        FolderPresence.of(root, volumes: volumes) == .disconnected ? Reason.gamesLocationDisconnected.with(["volume": volumeName]) : nil
    }

    /// Makes the folders when the root's drive is connected; otherwise throws why it can't.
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

    /// The name of the drive the root is on, as the system mounts it, or empty for the start-up disk.
    var volumeName: String {
        FolderPresence.volumeName(of: root, volumes: volumes)
    }

    var chunks: URL { root.appending(path: "chunks", directoryHint: .isDirectory) }
    var partial: URL { root.appending(path: "partial", directoryHint: .isDirectory) }
    var builds: URL { root.appending(path: "builds", directoryHint: .isDirectory) }

    func chunk(_ digest: Digest) -> URL {
        chunks.appending(path: Self.fileName(digest.rawValue))
    }

    /// Where a chunk is downloaded to before it is verified and kept.
    func download(_ digest: Digest) -> URL {
        downloadFolder(digest).appending(path: "chunk")
    }

    /// Makes the folder a chunk's download lands in and returns where the download goes. What the
    /// transport keeps there to resume stays as long as the download is wanted.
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

    /// A chunk's download folder as a path under the root.
    func downloadPath(_ digest: Digest) -> String {
        "partial/" + Self.fileName(digest.rawValue)
    }

    var cableWants: URL { root.appending(path: CableWantList.fileName) }

    /// Replaces the list of chunks a Mac on the cable may write.
    func writeCableWants(_ list: CableWantList) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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

    /// Moves a verified download into the chunk store. A chunk already there is the same bytes
    /// and stays; the download is dropped.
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

    /// Moves a build laid out in `placing` to its final folder, in place of an older layout there.
    func keepBuild(_ request: BuildRequestID) throws(Reason) {
        try FolderSwap.put(placing(request), at: build(request))
    }

    func installed(_ build: InstallRecord.Build, on device: DeviceInfo) -> InstalledBuild {
        InstalledBuild(
            request: build.request,
            artifact: build.artifact,
            files: Dictionary(uniqueKeysWithValues: build.chunks(for: device).map { ($0.digest, chunk($0.digest)) }),
            folder: self.build(build.request),
            joined: build.joined(for: device)
        )
    }

    /// The disk space chunks take, counting each digest once.
    func size(of digests: Set<Digest>) -> Int64 {
        digests.reduce(0) { $0 + Self.size(of: chunk($1)) }
    }

    /// The disk space a chunk still takes to download: none once it is stored, else its size
    /// without what its download already has on the disk.
    func missingBytes(of chunk: Chunk) -> Int64 {
        has(chunk.digest) ? 0 : max(0, chunk.size - Self.diskSize(of: downloadFolder(chunk.digest)))
    }

    /// Makes stored chunks read-only. A build's files are links to them, so nothing writing into a
    /// build may ever change the store.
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

    /// What cleanup must leave alone: chunks (stored or downloading, with everything in their
    /// download folder) and build folders (placed or being placed).
    struct Protected: Sendable {
        var digests: Set<Digest> = []
        var requests: Set<BuildRequestID> = []

        mutating func formUnion(_ other: Protected) {
            digests.formUnion(other.digests)
            requests.formUnion(other.requests)
        }
    }

    /// Deletes every chunk, download and build folder nothing refers to any more, and nothing
    /// while the drive isn't connected.
    func collect(keeping protected: Protected) {
        guard (try? available()) != nil else { return }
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
    }

    /// File names are the id's UTF-8 bytes in lowercase hex: any id fits, and two ids never
    /// meet on a case-insensitive volume.
    static func fileName(_ id: String) -> String {
        id.utf8.map { String(format: "%02x", $0) }.joined()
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

    /// What the files under `url` take on the disk, which is less than their size where one has
    /// holes a transport hasn't filled yet.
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
