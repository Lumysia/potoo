import Foundation
import PotooInterface

/// A console's keys and system data on this device. The keys file is kept only to open system
/// software at import; games read the data archives unpacked under the engine's system folder,
/// one folder per archive named by its id.
public actor ConsoleSystemFiles: SystemFiles {
    static let archivesFolder = "sysdata"
    static let versionArchive = "0100000000000809"
    static let largestKeysFile = 1 << 20

    private let keysFile: URL
    private let archives: URL

    /// `systemFolder` is the folder the engine reads a console's own files from.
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
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.largestKeysFile else { throw Reason.notConsoleKeys }
            let data = try Data(contentsOf: file)
            _ = try ConsoleKeys(data)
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

    public func removeKeys() async throws(Reason) {
        try Self.remove(keysFile)
    }

    public func removeSystemData() async throws(Reason) {
        try Self.remove(archives)
    }

    public func importSystemData(from folder: URL) async throws(Reason) {
        guard let text = try? Data(contentsOf: keysFile) else { throw .consoleKeysNeeded }
        let keys = try ConsoleKeys(text)
        let staging = archives.appendingPathExtension("importing")
        try Self.remove(staging)
        do {
            guard try Self.unpack(folder, keys: keys, into: staging) > 0 else { throw Reason.notSystemSoftware }
            let previous = archives.appendingPathExtension("previous")
            try Self.remove(previous)
            if FileManager.default.fileExists(atPath: archives.path) { try FileManager.default.moveItem(at: archives, to: previous) }
            try FileManager.default.moveItem(at: staging, to: archives)
            try Self.remove(previous)
        } catch {
            try? Self.remove(staging)
            if case ContentArchive.Failure.missingKey(let generation) = error { throw Reason.consoleKeysTooOld.with(["generation": String(generation)]) }
            throw Reason(error)
        }
    }

    /// Unpacks every data archive among the folder's content archives; returns how many.
    private static func unpack(_ folder: URL, keys: ConsoleKeys, into staging: URL) throws -> Int {
        var unpacked = 0
        for file in contentArchives(in: folder) {
            try Task.checkCancellation()
            let archive: ContentArchive
            do {
                archive = try ContentArchive(file, keys: keys)
            } catch ContentArchive.Failure.unreadable {
                continue
            }
            defer { archive.close() }
            guard archive.isSystemData, let image = try? FileImage(archive) else { continue }
            try image.extract(to: staging.appendingPathComponent(String(format: "%016llx", archive.title), isDirectory: true))
            unpacked += 1
        }
        return unpacked
    }

    /// A system software folder holds content archives as `<id>.nca` files, or as folders of
    /// that name with the archive in a file `00`.
    private static func contentArchives(in folder: URL) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        let files = walker?.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true } ?? []
        return files.filter { isArchive($0) || ($0.lastPathComponent == "00" && isArchive($0.deletingLastPathComponent())) }.sorted { $0.path < $1.path }
    }

    private static func isArchive(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "nca"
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
