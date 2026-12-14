import Crypto
import Foundation
import PotooInterface

public struct CloudSaveFile: Codable, Hashable, Sendable {
    public enum State: Codable, Hashable, Sendable {
        case readable
        case newerFormat(version: Int)
        case damaged(String)
        case notDownloaded

        var explanation: String {
            switch self {
            case .readable: "readable"
            case .newerFormat(let version): "written in format version \(version), which this tool does not read"
            case .damaged(let reason): "damaged: \(reason)"
            case .notDownloaded: "not downloaded (an iCloud placeholder or an evicted file); run potoo-convert prepare in a Terminal window on the Mac, then copy it again"
            }
        }
    }

    public var path: String
    public var state: State
    public var hash: String?
    public var saved: Date?
    public var title: String?
    public var device: String?
    public var entries: Int
    public var files: Int
    public var bytes: Int64

    public var isReadable: Bool { state == .readable }

    public var fingerprint: SaveFingerprint {
        SaveFingerprint(hash: hash, saved: saved, files: files, bytes: bytes)
    }
}

enum CloudArchive {
    static func inspect(_ url: URL, relativePath: String) -> CloudSaveFile {
        func result(_ state: CloudSaveFile.State, hash: String? = nil, saved: Date? = nil, title: String? = nil, device: String? = nil, entries: Int = 0, files: Int = 0, bytes: Int64 = 0) -> CloudSaveFile {
            CloudSaveFile(path: relativePath, state: state, hash: hash, saved: saved, title: title, device: device, entries: entries, files: files, bytes: bytes)
        }
        if Files.isEvicted(url) { return result(.notDownloaded) }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)\(CloudFolders.placeholderExtension)")
            return result(Files.exists(placeholder) ? .notDownloaded : .damaged("cannot be opened"))
        }
        defer { try? handle.close() }
        var reader = ByteReader(handle: handle)
        guard let header = reader.take(EngineSaveFormat.headerSize), Array(header.prefix(8)) == EngineSaveFormat.magic else { return result(.damaged("not a DMSYNC1 file")) }
        let version = Int(header.uint32(at: 8))
        guard version == 1 else { return result(.newerFormat(version: version)) }
        let count = Int(header.uint32(at: 12))
        let hash = header.text(16, 32)
        let saved = Date(timeIntervalSince1970: TimeInterval(header.int64(at: 48)))
        let title = header.text(56, 24)
        let device = header.text(80, 64)
        func described(_ state: CloudSaveFile.State, files: Int = 0, bytes: Int64 = 0) -> CloudSaveFile {
            result(state, hash: hash.isEmpty ? nil : hash, saved: saved, title: title, device: device, entries: count, files: files, bytes: bytes)
        }
        guard count <= 10_000 else { return described(.damaged("too many entries")) }
        var sha = SHA256()
        var files = 0
        var bytes: Int64 = 0
        for _ in 0..<count {
            guard let entry = reader.take(EngineSaveFormat.entryHeaderSize), let type = EngineSaveFormat.EntryType(rawValue: entry[0]) else { return described(.damaged("an entry is cut off or unknown")) }
            let pathLength = Int(entry.uint16(at: 2)), guestLength = Int(entry.uint16(at: 4)), size = entry.uint64(at: 8)
            guard let path = reader.take(pathLength), let guest = reader.take(guestLength) else { return described(.damaged("an entry is cut off")) }
            sha.update(data: entry.prefix(EngineSaveFormat.hashedHeaderBytes))
            sha.update(data: path)
            sha.update(data: guest)
            guard type != .folder else { continue }
            guard size <= 1 << 40, reader.feed(Int(size), into: &sha) else { return described(.damaged("a file is cut off")) }
            if type == .file {
                files += 1
                bytes += Int64(size)
            }
        }
        guard reader.take(8).map({ Array($0) }) == EngineSaveFormat.trailer, reader.atEnd else { return described(.damaged("the end marker is missing or bytes follow it")) }
        let computed = files > 0 ? EngineSaveFormat.hex(of: sha.finalize()) : ""
        guard computed == hash else { return described(.damaged("the contents do not match the hash in its header")) }
        return described(.readable, files: files, bytes: bytes)
    }
}

private struct ByteReader {
    let handle: FileHandle
    var atEnd: Bool { ((try? handle.readBlock(upToCount: 1)) ?? Data()).isEmpty }

    mutating func take(_ count: Int) -> Data? {
        guard count > 0 else { return Data() }
        guard let data = try? handle.readBlock(upToCount: count), data.count == count else { return nil }
        return data
    }

    mutating func feed(_ count: Int, into sha: inout SHA256) -> Bool {
        var left = count
        while left > 0 {
            guard let part = try? handle.readBlock(upToCount: min(left, EngineSaveFormat.chunk)), !part.isEmpty else { return false }
            sha.update(data: part)
            left -= part.count
        }
        return true
    }
}

private extension Data {
    func uint16(at offset: Int) -> UInt16 { UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8 }

    func uint32(at offset: Int) -> UInt32 { UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16 }

    func uint64(at offset: Int) -> UInt64 { UInt64(uint32(at: offset)) | UInt64(uint32(at: offset + 4)) << 32 }

    func int64(at offset: Int) -> Int64 { Int64(bitPattern: uint64(at: offset)) }

    func text(_ offset: Int, _ length: Int) -> String {
        let bytes = self[(startIndex + offset)..<(startIndex + offset + length)].prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}
