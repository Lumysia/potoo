import Foundation
import PotooInterface

public enum FolderArchive {
    public static func write(_ folder: URL, to archive: URL) throws(Reason) {
        let entries = try self.entries(of: folder)
        guard FileManager.default.createFile(atPath: archive.path, contents: nil), let output = try? FileHandle(forWritingTo: archive) else {
            throw Reason.unexpected.with(["operation": "archive-create"])
        }
        defer { try? output.close() }
        do {
            for entry in entries {
                try output.write(contentsOf: try header(for: entry))
                guard entry.isFile else { continue }
                let input = try FileHandle(forReadingFrom: entry.url)
                defer { try? input.close() }
                while let block = try input.readBlock(upToCount: 8 << 20), !block.isEmpty {
                    try output.write(contentsOf: block)
                }
                let padding = (512 - Int(entry.size % 512)) % 512
                if padding > 0 { try output.write(contentsOf: Data(count: padding)) }
            }
            try output.write(contentsOf: Data(count: 1024))
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": "archive-write", "error": String(describing: error)])
        }
    }

    struct Entry {
        var path: String
        var url: URL
        var isDirectory: Bool
        var executable: Bool
        var link: String?
        var size: Int64

        var isFile: Bool { !isDirectory && link == nil }
    }

    static func entries(of folder: URL) throws(Reason) -> [Entry] {
        let base = folder.standardizedFileURL.path
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base, isDirectory: &isFolder), isFolder.boolValue else {
            throw Reason.notFound.with(["folder": folder.lastPathComponent])
        }
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            throw Reason.notFound.with(["folder": folder.lastPathComponent])
        }
        var entries: [Entry] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            let path = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            if values?.isSymbolicLink == true {
                guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path), InsideLink.isInside(link, from: path), link.utf8.count <= 100 else {
                    throw Reason.unsupported.with(["symlink": url.lastPathComponent])
                }
                entries.append(Entry(path: path, url: url, isDirectory: false, executable: false, link: link, size: 0))
                continue
            }
            let isDirectory = values?.isDirectory == true
            let executable = !isDirectory && FileManager.default.isExecutableFile(atPath: url.path)
            entries.append(Entry(path: isDirectory ? path + "/" : path, url: url, isDirectory: isDirectory, executable: executable, link: nil, size: isDirectory ? 0 : Int64(values?.fileSize ?? 0)))
        }
        return entries.sorted { Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8)) }
    }

    static func header(for entry: Entry) throws(Reason) -> Data {
        let (prefix, name) = try split(entry.path)
        guard entry.size <= 0o77777777777 else { throw Reason.tooLarge.with(["path": entry.path]) }
        var block = [UInt8](repeating: 0, count: 512)
        put(name, at: 0, width: 100, in: &block)
        put(octal(entry.isDirectory ? 0o755 : entry.executable ? 0o755 : 0o644, width: 8), at: 100, width: 8, in: &block)
        put(octal(0, width: 8), at: 108, width: 8, in: &block)
        put(octal(0, width: 8), at: 116, width: 8, in: &block)
        put(octal(UInt64(entry.size), width: 12), at: 124, width: 12, in: &block)
        put(octal(0, width: 12), at: 136, width: 12, in: &block)
        put(String(repeating: " ", count: 8), at: 148, width: 8, in: &block)
        block[156] = entry.isDirectory ? UInt8(ascii: "5") : entry.link == nil ? UInt8(ascii: "0") : UInt8(ascii: "2")
        put(entry.link ?? "", at: 157, width: 100, in: &block)
        put("ustar", at: 257, width: 6, in: &block)
        put("00", at: 263, width: 2, in: &block)
        put(prefix, at: 345, width: 155, in: &block)
        let checksum = block.reduce(0) { $0 + UInt64($1) }
        put(octal(checksum, width: 7), at: 148, width: 6, in: &block)
        block[154] = 0
        return Data(block)
    }

    private static func split(_ path: String) throws(Reason) -> (prefix: String, name: String) {
        let bytes = Array(path.utf8)
        if bytes.count <= 100 { return ("", path) }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let suffix = path.hasSuffix("/") ? "/" : ""
        for index in trimmed.indices.reversed() where trimmed[index] == "/" {
            let prefix = String(trimmed[..<index])
            let name = String(trimmed[trimmed.index(after: index)...]) + suffix
            if prefix.utf8.count <= 155, name.utf8.count <= 100 { return (prefix, name) }
        }
        throw Reason.tooLarge.with(["path": path])
    }

    private static func octal(_ value: UInt64, width: Int) -> String {
        let digits = String(value, radix: 8)
        return String(repeating: "0", count: max(0, width - 1 - digits.count)) + digits
    }

    private static func put(_ text: String, at offset: Int, width: Int, in block: inout [UInt8]) {
        for (index, byte) in text.utf8.prefix(width).enumerated() {
            block[offset + index] = byte
        }
    }
}
