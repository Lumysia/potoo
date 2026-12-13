import Foundation
@testable import PotooConvert

enum DMSyncWriter {
    @discardableResult
    static func write(save base: URL, includesDeviceSave: Bool = true, title: String, to destination: URL) throws -> SaveFingerprint {
        let folders = LocalSaveFolders(base: base, includesDeviceSave: includesDeviceSave)
        let fingerprint = try SavePacker.fingerprint(of: folders)
        var body = Data()
        var count: UInt32 = 0
        func add(_ type: EngineSaveFormat.EntryType, _ path: String, _ payload: Data, modified: Int64) {
            let header = EngineSaveFormat.entryHeader(type: type, pathLength: path.utf8.count, guestLength: 0, size: UInt64(payload.count), modified: modified)
            body += Data(header) + Data(path.utf8) + payload
            count += 1
        }
        func walk(_ directory: URL, _ relative: String) {
            for name in Files.names(in: directory) where name != ".DS_Store" {
                let url = directory.appendingPathComponent(name)
                if Files.isDirectory(url) { add(.folder, relative + "/" + name, Data(), modified: Files.modified(url).map(Files.seconds) ?? 0); walk(url, relative + "/" + name) } else if Files.isRegular(url) { add(.file, relative + "/" + name, Files.data(url)!, modified: Files.modified(url).map(Files.seconds) ?? 0) }
            }
        }
        for (index, folder) in folders.folders.enumerated() where Files.isDirectory(folder) && !Files.names(in: folder).filter({ $0 != ".DS_Store" }).isEmpty { walk(folder, EngineSaveFormat.folderNames[index]) }
        if fingerprint.files > 0 {
            for (index, record) in folders.sizeRecords.enumerated() {
                if let text = Files.text(record), let canonical = EngineSaveFormat.canonicalSizeRecord(text) { add(.size, EngineSaveFormat.sizeNames[index], Data(canonical.utf8), modified: Files.modified(record).map(Files.seconds) ?? 0) }
            }
        }
        var header = [UInt8](repeating: 0, count: EngineSaveFormat.headerSize)
        header.replaceSubrange(0..<8, with: EngineSaveFormat.magic)
        withUnsafeBytes(of: UInt32(1).littleEndian) { header.replaceSubrange(8..<12, with: $0) }
        withUnsafeBytes(of: count.littleEndian) { header.replaceSubrange(12..<16, with: $0) }
        let hash = Array((fingerprint.hash ?? "").utf8)
        header.replaceSubrange(16..<(16 + hash.count), with: hash)
        withUnsafeBytes(of: Int64(fingerprint.saved?.timeIntervalSince1970 ?? 0).littleEndian) { header.replaceSubrange(48..<56, with: $0) }
        let titleBytes = Array(title.uppercased().utf8)
        header.replaceSubrange(56..<(56 + titleBytes.count), with: titleBytes)
        let device = Array("Mac16,1".utf8)
        header.replaceSubrange(80..<(80 + device.count), with: device)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (Data(header) + body + Data(EngineSaveFormat.trailer)).write(to: destination)
        return fingerprint
    }
}

extension Snap.Tree {
    func save(_ path: String, marker: String, modified: Int64 = 1_700_000_000) {
        write("\(path)/slot.dat", marker, modified: modified)
    }

    func macSave(_ path: String, marker: String, modified: Int64 = 1_700_000_000) {
        writeMac("\(path)/slot.dat", marker, modified: modified)
    }
}
