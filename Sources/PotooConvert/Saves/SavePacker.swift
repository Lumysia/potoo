import Crypto
import Foundation
import PotooInterface

public struct SaveFingerprint: Codable, Hashable, Sendable {
    public var hash: String?
    public var saved: Date?
    public var files: Int
    public var bytes: Int64

    public static let empty = SaveFingerprint(hash: nil, saved: nil, files: 0, bytes: 0)

    public var isEmpty: Bool { hash == nil }
}

enum EngineSaveFormat {
    static let guestNameAttribute = "org.d2rmobile.guest-name"
    static let headerSize = 144
    static let entryHeaderSize = 24
    static let hashedHeaderBytes = 16
    static let magic = Array("DMSYNC1\n".utf8)
    static let trailer = Array("DMSYNCE\n".utf8)
    static let folderNames = ["save", "save_device"]
    static let sizeNames = ["save.size", "save_device.size"]
    static let hashDigits = 32
    static let chunk = 1 << 16

    enum EntryType: UInt8 {
        case folder = 1
        case file = 2
        case size = 3
    }

    static func entryHeader(type: EntryType, pathLength: Int, guestLength: Int, size: UInt64, modified: Int64) -> [UInt8] {
        var header = [UInt8](repeating: 0, count: entryHeaderSize)
        header[0] = type.rawValue
        withUnsafeBytes(of: UInt16(pathLength).littleEndian) { header.replaceSubrange(2..<4, with: $0) }
        withUnsafeBytes(of: UInt16(guestLength).littleEndian) { header.replaceSubrange(4..<6, with: $0) }
        withUnsafeBytes(of: size.littleEndian) { header.replaceSubrange(8..<16, with: $0) }
        withUnsafeBytes(of: modified.littleEndian) { header.replaceSubrange(16..<24, with: $0) }
        return header
    }

    static func hex(of digest: SHA256.Digest) -> String {
        digest.prefix(hashDigits / 2).map { String(format: "%02x", $0) }.joined()
    }

    static func canonicalSizeRecord(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.count < 128, !text.utf8.contains(0) else { return nil }
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        guard parts.count == 2, let size = Int64(parts[0]), let journal = Int64(parts[1]), size > 0, journal >= 0 else { return nil }
        return "\(size) \(journal)\n"
    }
}

struct LocalSaveFolders: Hashable, Sendable {
    var account: URL
    var device: URL?
    var accountSize: URL
    var deviceSize: URL?

    init(base: URL, includesDeviceSave: Bool) {
        account = base
        accountSize = URL(fileURLWithPath: base.path + ".size")
        device = includesDeviceSave ? URL(fileURLWithPath: base.path + "_device") : nil
        deviceSize = includesDeviceSave ? URL(fileURLWithPath: base.path + "_device.size") : nil
    }

    var folders: [URL] { [account] + (device.map { [$0] } ?? []) }

    var sizeRecords: [URL] { [accountSize] + (deviceSize.map { [$0] } ?? []) }
}

enum SavePacker {
    struct PackError: Error, CustomStringConvertible {
        var path: String
        var reason: String
        var description: String { "\(path): \(reason)" }
    }

    static func fingerprint(of save: LocalSaveFolders) throws -> SaveFingerprint {
        var packer = Packer()
        for (index, folder) in save.folders.enumerated() where try hasEntries(folder) {
            try packer.walk(folder, relative: EngineSaveFormat.folderNames[index])
        }
        if packer.files > 0 {
            for (index, record) in save.sizeRecords.enumerated() {
                try packer.packSizeRecord(record, relative: EngineSaveFormat.sizeNames[index])
            }
        }
        return packer.finish()
    }

    private static func hasEntries(_ directory: URL) throws -> Bool {
        guard Files.isDirectory(directory) else { return false }
        return Files.names(in: directory).contains { $0 != ".DS_Store" }
    }

    private struct Packer {
        var sha = SHA256()
        var files = 0
        var bytes: Int64 = 0
        var saved: Int64 = 0

        mutating func walk(_ directory: URL, relative: String) throws {
            for name in Files.names(in: directory) where name != ".DS_Store" {
                let url = directory.appendingPathComponent(name)
                let path = relative + "/" + name
                switch Files.kind(url) {
                case .typeDirectory:
                    try pack(url, relative: path, type: .folder)
                    try walk(url, relative: path)
                case .typeRegular:
                    try pack(url, relative: path, type: .file)
                default:
                    continue
                }
            }
        }

        mutating func pack(_ url: URL, relative: String, type: EngineSaveFormat.EntryType) throws {
            let guest = Files.guestName(at: url, attribute: EngineSaveFormat.guestNameAttribute)
            let path = Data(relative.utf8)
            guard path.count <= Int(UInt16.max) else { throw PackError(path: relative, reason: "path too long") }
            let isFile = type == .file
            let size = isFile ? UInt64(Files.size(url) ?? 0) : 0
            let modified = Files.modified(url).map(Files.seconds) ?? 0
            let header = EngineSaveFormat.entryHeader(type: type, pathLength: path.count, guestLength: guest.count, size: size, modified: modified)
            sha.update(data: header.prefix(EngineSaveFormat.hashedHeaderBytes))
            sha.update(data: path)
            sha.update(data: guest)
            guard isFile else { return }
            try feedContents(of: url, size: size)
            files += 1
            bytes += Int64(size)
            saved = max(saved, modified)
        }

        mutating func feedContents(of url: URL, size: UInt64) throws {
            guard let handle = try? FileHandle(forReadingFrom: url) else { throw PackError(path: url.path, reason: "cannot be read") }
            defer { try? handle.close() }
            var left = size
            while left > 0 {
                let want = Int(min(left, UInt64(EngineSaveFormat.chunk)))
                guard let part = try? handle.readBlock(upToCount: want), !part.isEmpty else { throw PackError(path: url.path, reason: "ends before its recorded size") }
                sha.update(data: part)
                left -= UInt64(part.count)
            }
        }

        mutating func packSizeRecord(_ url: URL, relative: String) throws {
            guard Files.isRegular(url), let text = Files.text(url), let canonical = EngineSaveFormat.canonicalSizeRecord(text) else { return }
            let payload = Data(canonical.utf8)
            let path = Data(relative.utf8)
            let modified = Files.modified(url).map(Files.seconds) ?? 0
            let header = EngineSaveFormat.entryHeader(type: .size, pathLength: path.count, guestLength: 0, size: UInt64(payload.count), modified: modified)
            sha.update(data: header.prefix(EngineSaveFormat.hashedHeaderBytes))
            sha.update(data: path)
            sha.update(data: payload)
            saved = max(saved, modified)
        }

        func finish() -> SaveFingerprint {
            guard files > 0 else { return .empty }
            return SaveFingerprint(hash: EngineSaveFormat.hex(of: sha.finalize()), saved: Date(timeIntervalSince1970: TimeInterval(saved)), files: files, bytes: bytes)
        }
    }
}
