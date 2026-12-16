import Crypto
import Foundation

/// One content archive (NCA) of a console's system software, opened far enough to read the
/// file system image of a data archive. Only what system data needs is read: version 3
/// archives, sections that are plain or in counter mode.
struct ContentArchive {
    enum Failure: Error, Equatable {
        /// Not a content archive these keys open.
        case unreadable
        /// The archive needs a key generation the keys file doesn't have.
        case missingKey(generation: Int)
    }

    static let headerSize = 0xC00
    static let sectorSize = 0x200
    /// The content types that hold system data: data, and the data a console lets every program read.
    static let dataContents: Set<UInt8> = [4, 5]

    let contentType: UInt8
    let title: UInt64
    private let handle: FileHandle
    private let image: Image?

    private struct Image {
        var start: UInt64
        var size: UInt64
        var key: SymmetricKey?
        var counter: [UInt8]
    }

    init(_ file: URL, keys: ConsoleKeys) throws {
        handle = try FileHandle(forReadingFrom: file)
        guard let encrypted = try handle.read(upToCount: Self.headerSize), encrypted.count == Self.headerSize else { throw Failure.unreadable }
        let header = try BlockCipher.xts(Array(encrypted), keys: keys.header, sectorSize: Self.sectorSize, .decrypt)
        guard Array(header[0x200..<0x204]) == Array("NCA3".utf8) else { throw Failure.unreadable }
        contentType = header[0x205]
        title = header.integer(at: 0x210)
        image = try Self.image(in: header, keys: keys)
    }

    var isSystemData: Bool { Self.dataContents.contains(contentType) && image != nil }

    private static func image(in header: [UInt8], keys: ConsoleKeys) throws -> Image? {
        for section in 0..<4 {
            let entry = 0x240 + section * 0x10
            let first: UInt32 = header.integer(at: entry), last: UInt32 = header.integer(at: entry + 4)
            guard last > first else { continue }
            let fs = 0x400 + section * 0x200
            guard header[fs + 3] == 3, Array(header[fs + 8..<fs + 12]) == Array("IVFC".utf8) else { continue }
            let offset: UInt64 = header.integer(at: fs + 0x90), size: UInt64 = header.integer(at: fs + 0x98)
            let start = UInt64(first) * UInt64(sectorSize) + offset
            let counter = Array(header[fs + 0x140..<fs + 0x148].reversed())
            switch header[fs + 4] {
            case 1:
                return Image(start: start, size: size, key: nil, counter: counter)
            case 3:
                let generation = max(Int(max(header[0x206], header[0x220])) - 1, 0)
                guard let area = ConsoleKeys.KeyArea(rawValue: Int(header[0x207])), let wrapping = keys.keyAreaKey(area, generation: generation) else {
                    throw Failure.missingKey(generation: generation)
                }
                let key = try BlockCipher.decrypt(Array(header[0x320..<0x330]), key: wrapping)
                return Image(start: start, size: size, key: SymmetricKey(data: key), counter: counter)
            default:
                continue
            }
        }
        return nil
    }

    var imageSize: UInt64 { image?.size ?? 0 }

    /// Bytes of the file system image, decrypted.
    func read(_ offset: UInt64, _ count: Int) throws -> Data {
        guard let image, count >= 0, offset <= image.size, UInt64(count) <= image.size - offset else { throw Failure.unreadable }
        let block = UInt64(BlockCipher.blockSize)
        let absolute = image.start + offset
        let aligned = absolute / block * block
        let lead = Int(absolute - aligned)
        try handle.seek(toOffset: aligned)
        var wanted = lead + count
        wanted += (BlockCipher.blockSize - wanted % BlockCipher.blockSize) % BlockCipher.blockSize
        guard var data = try handle.read(upToCount: wanted), data.count >= lead + count else { throw Failure.unreadable }
        if let key = image.key { data = try BlockCipher.counter(data, key: key, upper: image.counter, offset: aligned) }
        return data.subdata(in: data.startIndex + lead..<data.startIndex + lead + count)
    }

    func close() {
        try? handle.close()
    }
}

extension Collection where Element == UInt8, Index == Int {
    /// A little-endian integer at `offset` from the start.
    func integer<Value: FixedWidthInteger>(at offset: Int) -> Value {
        var value: Value = 0
        for index in 0..<MemoryLayout<Value>.size {
            value |= Value(self[startIndex + offset + index]) << Value(index * 8)
        }
        return value
    }
}
