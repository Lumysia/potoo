import Foundation

#if canImport(Darwin)
import Darwin
#endif

enum SaveStaging {
    static func stage(_ copy: SaveCopy, from snapshot: Snapshot, into folder: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        switch copy.origin {
        case .device:
            guard let account = copy.folders.first else { throw StagingError(path: folder.path, reason: "the chosen save names no folder") }
            try manager.copyItem(at: snapshot.root.appendingPathComponent(account), to: folder.appendingPathComponent(EngineSaveFormat.folderNames[0]))
            for sibling in copy.siblings {
                guard let name = name(of: sibling) else { continue }
                try manager.copyItem(at: snapshot.root.appendingPathComponent(sibling.path), to: folder.appendingPathComponent(name))
            }
        case .cloud:
            guard let file = copy.cloudFile else { throw StagingError(path: folder.path, reason: "the chosen cloud copy names no file") }
            try unpack(snapshot.root.appendingPathComponent(file), into: folder)
        }
        let staged = try SavePacker.fingerprint(of: LocalSaveFolders(base: folder.appendingPathComponent(EngineSaveFormat.folderNames[0]), includesDeviceSave: true))
        guard staged.hash == copy.fingerprint.hash else {
            throw StagingError(path: folder.path, reason: "the staged save hashes to \(staged.hash ?? "nothing"), not \(copy.fingerprint.hash ?? "nothing")")
        }
    }

    private static let deviceSizeSuffix = String(EngineSaveFormat.sizeNames[1].dropFirst(EngineSaveFormat.folderNames[0].count))

    private static func name(of sibling: SaveSibling) -> String? {
        switch sibling.kind {
        case .deviceSave: EngineSaveFormat.folderNames[1]
        case .sizeRecord: sibling.path.hasSuffix(deviceSizeSuffix) ? EngineSaveFormat.sizeNames[1] : EngineSaveFormat.sizeNames[0]
        case .usersRegistry: nil
        }
    }

    static func unpack(_ archive: URL, into folder: URL) throws {
        let data = try Data(contentsOf: archive)
        var at = EngineSaveFormat.headerSize
        guard data.count >= at, Array(data.prefix(8)) == EngineSaveFormat.magic else { throw StagingError(path: archive.path, reason: "not a DMSYNC1 file") }
        let count = Int(data.number(at: 12, bytes: 4))
        func take(_ length: Int) throws -> Data {
            guard length >= 0, at + length <= data.count else { throw StagingError(path: archive.path, reason: "cut off") }
            defer { at += length }
            return data.subdata(in: (data.startIndex + at)..<(data.startIndex + at + length))
        }
        for _ in 0..<count {
            let header = try take(EngineSaveFormat.entryHeaderSize)
            guard let type = EngineSaveFormat.EntryType(rawValue: header[header.startIndex]) else { throw StagingError(path: archive.path, reason: "unknown entry") }
            let path = String(decoding: try take(Int(header.number(at: 2, bytes: 2))), as: UTF8.self)
            let guest = try take(Int(header.number(at: 4, bytes: 2)))
            let size = Int(header.number(at: 8, bytes: 8))
            let modified = Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: header.number(at: 16, bytes: 8))))
            guard safe(path, type: type) else { throw StagingError(path: archive.path, reason: "entry path \(path) leaves the save") }
            let target = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if type == .folder {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try take(size).write(to: target)
            }
            if !guest.isEmpty { try setGuestName(guest, on: target) }
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
        }
        guard try take(8) == Data(EngineSaveFormat.trailer) else { throw StagingError(path: archive.path, reason: "the end marker is missing") }
    }

    private static func safe(_ path: String, type: EngineSaveFormat.EntryType) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
        if type == .size { return EngineSaveFormat.sizeNames.contains(path) }
        return parts.count > 1 && EngineSaveFormat.folderNames.contains(String(parts[0]))
    }

    private static func setGuestName(_ value: Data, on url: URL) throws {
        #if canImport(Darwin)
        let status = value.withUnsafeBytes { setxattr(url.path, EngineSaveFormat.guestNameAttribute, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        guard status == 0 else { throw StagingError(path: url.path, reason: "cannot set its guest name") }
        #else
        throw StagingError(path: url.path, reason: "guest names can only be written on Apple systems")
        #endif
    }
}

struct StagingError: Error, CustomStringConvertible {
    var path: String
    var reason: String
    var description: String { "\(path): \(reason)" }
}

private extension Data {
    func number(at offset: Int, bytes: Int) -> UInt64 {
        (0..<bytes).reduce(UInt64(0)) { $0 | UInt64(self[startIndex + offset + $1]) << (8 * $1) }
    }
}
