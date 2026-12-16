import Foundation

/// The read-only file system image (RomFS) inside a data archive: lists its files and copies
/// them out. Names come from the image, so each is checked before it becomes a path.
struct FileImage {
    struct File: Equatable {
        var path: [String]
        var offset: UInt64
        var size: UInt64
    }

    private static let none: UInt32 = 0xFFFF_FFFF
    private static let headerSize = 0x50
    private static let largestTable: UInt64 = 64 << 20
    private static let piece = 4 << 20

    let archive: ContentArchive
    let files: [File]

    init(_ archive: ContentArchive) throws {
        self.archive = archive
        let header = Array(try archive.read(0, Self.headerSize))
        guard header.integer(at: 0) == UInt64(Self.headerSize) else { throw ContentArchive.Failure.unreadable }
        let directories = try Self.table(archive, header, at: 0x18)
        let entries = try Self.table(archive, header, at: 0x38)
        let data: UInt64 = header.integer(at: 0x48)
        var files: [File] = []
        var pending: [(offset: Int, path: [String])] = [(0, [])]
        var listed = 1
        while let (directory, path) = pending.popLast() {
            guard directory + 0x18 <= directories.count else { throw ContentArchive.Failure.unreadable }
            var child: UInt32 = directories.integer(at: directory + 8)
            while child != Self.none {
                listed += 1
                guard listed <= directories.count, Int(child) + 0x18 <= directories.count else { throw ContentArchive.Failure.unreadable }
                pending.append((Int(child), path + [try Self.name(in: directories, at: Int(child) + 0x14)]))
                child = directories.integer(at: Int(child) + 4)
            }
            var next: UInt32 = directories.integer(at: directory + 12)
            while next != Self.none {
                let entry = Int(next)
                guard entry + 0x20 <= entries.count, files.count < entries.count else { throw ContentArchive.Failure.unreadable }
                let start: UInt64 = entries.integer(at: entry + 8), size: UInt64 = entries.integer(at: entry + 16)
                guard start <= archive.imageSize, size <= archive.imageSize - start, data <= archive.imageSize - start - size else { throw ContentArchive.Failure.unreadable }
                files.append(File(path: path + [try Self.name(in: entries, at: entry + 0x1C)], offset: data + start, size: size))
                next = entries.integer(at: entry + 4)
            }
        }
        self.files = files
    }

    /// Copies every file into `folder`, keeping the image's own tree.
    func extract(to folder: URL) throws {
        for file in files {
            try Task.checkCancellation()
            let target = file.path.reduce(folder) { $0.appendingPathComponent($1) }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var copied: UInt64 = 0
            while copied < file.size {
                let count = Int(min(UInt64(Self.piece), file.size - copied))
                try output.write(contentsOf: try archive.read(file.offset + copied, count))
                copied += UInt64(count)
            }
        }
    }

    private static func table(_ archive: ContentArchive, _ header: [UInt8], at field: Int) throws -> [UInt8] {
        let offset: UInt64 = header.integer(at: field), size: UInt64 = header.integer(at: field + 8)
        guard size <= largestTable else { throw ContentArchive.Failure.unreadable }
        return Array(try archive.read(offset, Int(size)))
    }

    /// The name whose length field is at `field`: one path component, never a way out of the folder.
    private static func name(in table: [UInt8], at field: Int) throws -> String {
        guard field + 4 <= table.count else { throw ContentArchive.Failure.unreadable }
        let length = Int(table.integer(at: field) as UInt32)
        guard length > 0, field + 4 + length <= table.count else { throw ContentArchive.Failure.unreadable }
        let name = String(decoding: table[field + 4..<field + 4 + length], as: UTF8.self)
        guard name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw ContentArchive.Failure.unreadable }
        return name
    }
}
