import Foundation
import PotooInterface

public actor ConsoleSystemFiles: SystemFiles {
    static let archivesFolder = "sysdata"
    static let versionArchive = "0100000000000809"
    static let largestKeysFile = 1 << 20

    private let keysFile: URL
    private let archives: URL

    public init(keysFile: URL, systemFolder: URL) {
        self.keysFile = keysFile
        archives = systemFolder.appendingPathComponent(Self.archivesFolder, isDirectory: true)
    }

    public func state() async -> SystemFilesState {
        let manager = FileManager.default
        let version = (try? FileHandle(forReadingFrom: archives.appendingPathComponent(Self.versionArchive).appendingPathComponent("file"))).flatMap { handle in
            defer { try? handle.close() }
            return (try? handle.read(upToCount: 3)).flatMap { $0.count == 3 ? $0.map(String.init).joined(separator: ".") : nil }
        }
        return SystemFilesState(hasKeys: manager.fileExists(atPath: keysFile.path), hasSystemData: manager.fileExists(atPath: archives.path), systemVersion: version)
    }

    public func importKeys(from file: URL) async throws(Reason) {
        do {
            let data = try Self.keys(in: file)
            try FileManager.default.createDirectory(at: keysFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: keysFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keysFile.path)
            var kept = keysFile
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? kept.setResourceValues(values)
        } catch {
            throw Reason(error)
        }
    }

    private static func keys(in file: URL) throws -> Data {
        if let zip = try PickedZip(file) {
            let small = zip.files.filter { $0.size <= largestKeysFile }
            for file in small.filter({ $0.name.lowercased() == "prod.keys" }) + small.filter({ $0.name.lowercased().hasSuffix(".keys") }) {
                let data = try zip.data(of: file)
                if (try? ConsoleKeys(data)) != nil { return data }
            }
            throw Reason.notConsoleKeys
        }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= largestKeysFile else { throw Reason.notConsoleKeys }
        let data = try Data(contentsOf: file)
        _ = try ConsoleKeys(data)
        return data
    }

    public func removeKeys() async throws(Reason) {
        try Self.remove(keysFile)
    }

    public func removeSystemData() async throws(Reason) {
        try Self.remove(archives)
    }

    public func importSystemData(from source: URL) async throws(Reason) {
        guard let text = try? Data(contentsOf: keysFile) else { throw .consoleKeysNeeded }
        let keys = try ConsoleKeys(text)
        let staging = archives.appendingPathExtension("importing")
        try Self.remove(staging)
        do {
            guard try Self.unpack(source, keys: keys, into: staging) > 0 else { throw Reason.notSystemSoftware }
            try FolderSwap.put(staging, at: archives)
        } catch {
            try? Self.remove(staging)
            if case ContentArchive.Failure.missingKey(let generation) = error { throw Reason.consoleKeysTooOld.with(["generation": String(generation)]) }
            throw Reason(error)
        }
    }

    private static func unpack(_ source: URL, keys: ConsoleKeys, into staging: URL) throws -> Int {
        guard let zip = try PickedZip(source) else {
            guard (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != false else { throw Reason.archiveUnreadable }
            return try contentArchives(in: source).count { try unpack(archive: $0, keys: keys, into: staging) }
        }
        let work = staging.appendingPathExtension("nca")
        try remove(work)
        defer { try? remove(work) }
        return try zip.files.filter { holdsArchive($0.path) }.count { file in
            try zip.unpack(file, to: work)
            defer { try? remove(work) }
            return try unpack(archive: work, keys: keys, into: staging)
        }
    }

    /// Whether `file` held system data, now unpacked.
    private static func unpack(archive file: URL, keys: ConsoleKeys, into staging: URL) throws -> Bool {
        try Task.checkCancellation()
        let archive: ContentArchive
        do {
            archive = try ContentArchive(file, keys: keys)
        } catch ContentArchive.Failure.unreadable {
            return false
        }
        defer { archive.close() }
        guard archive.isSystemData, let image = try? FileImage(archive) else { return false }
        try image.extract(to: staging.appendingPathComponent(String(format: "%016llx", archive.title), isDirectory: true))
        return true
    }

    /// System software comes as content archives in `<id>.nca` files, or in folders of that name
    /// with the archive in a file `00`.
    private static func holdsArchive(_ path: String) -> Bool {
        let names = path.lowercased().split(separator: "/").suffix(2)
        return names.last?.hasSuffix(".nca") == true || (names.last == "00" && names.first?.hasSuffix(".nca") == true)
    }

    private static func contentArchives(in folder: URL) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        let files = walker?.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true } ?? []
        return files.filter { holdsArchive($0.path) }.sorted { $0.path < $1.path }
    }

    private static func remove(_ url: URL) throws(Reason) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw Reason(error)
        }
    }
}
