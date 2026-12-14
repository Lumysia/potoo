import Foundation
import PotooInterface

enum Ustar {
    static let block = 512
    private static let copyPiece = 1 << 20

    static func extract(_ archive: URL, into root: URL) throws(Reason) {
        guard let input = try? FileHandle(forReadingFrom: archive) else { throw Reason.notFound.with(["chunk": archive.lastPathComponent]) }
        defer { try? input.close() }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            while let header = try input.readBlock(upToCount: block), header.count == block {
                if header.allSatisfy({ $0 == 0 }) { return }
                try take(header, from: input, into: root)
            }
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
        throw Reason.damagedFile.with(["archive": "truncated"])
    }

    private static func take(_ header: Data, from input: FileHandle, into root: URL) throws {
        let bytes = [UInt8](header)
        guard String(decoding: bytes[257..<262], as: UTF8.self) == "ustar" else { throw Reason.damagedFile.with(["archive": "not-ustar"]) }
        let prefix = text(bytes[345..<500])
        let name = text(bytes[0..<100])
        let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
        guard let size = number(bytes[124..<136]), let mode = number(bytes[100..<108]) else { throw Reason.damagedFile.with(["archive": "header"]) }
        let target = try RelativePath.resolve(path, in: root)
        let manager = FileManager.default
        switch bytes[156] {
        case UInt8(ascii: "5"):
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
        case UInt8(ascii: "2"):
            let destination = text(bytes[157..<257])
            guard !destination.hasPrefix("/"), !destination.split(separator: "/").contains("..") else { throw Reason.malformed.with(["link": path]) }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(atPath: target.path, withDestinationPath: destination)
        case UInt8(ascii: "0"), 0:
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(size, from: input, to: target, executable: mode & 0o111 != 0)
        default:
            throw Reason.unsupported.with(["archive-entry": String(UnicodeScalar(bytes[156]))])
        }
        if bytes[156] != UInt8(ascii: "0"), bytes[156] != 0, size > 0 { try skip(size, in: input) }
    }

    private static func write(_ size: Int, from input: FileHandle, to target: URL, executable: Bool) throws {
        guard FileManager.default.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: executable ? 0o755 : 0o644]) else { throw Reason.unexpected.with(["create": target.lastPathComponent]) }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var left = size
        while left > 0 {
            guard let piece = try input.readBlock(upToCount: min(left, copyPiece)), !piece.isEmpty else { throw Reason.damagedFile.with(["archive": "truncated"]) }
            try output.write(contentsOf: piece)
            left -= piece.count
        }
        try skip(padding(size), in: input)
    }

    private static func skip(_ count: Int, in input: FileHandle) throws {
        guard count > 0 else { return }
        try input.seek(toOffset: try input.offset() + UInt64(count))
    }

    private static func padding(_ size: Int) -> Int {
        (block - size % block) % block
    }

    private static func text(_ field: ArraySlice<UInt8>) -> String {
        String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func number(_ field: ArraySlice<UInt8>) -> Int? {
        let digits = text(field).trimmingCharacters(in: .whitespaces)
        return digits.isEmpty ? 0 : Int(digits, radix: 8)
    }
}
