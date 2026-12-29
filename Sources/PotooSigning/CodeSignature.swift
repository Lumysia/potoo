import Crypto
import Foundation
import PotooInterface

enum Blob: UInt32 {
    case requirement = 0xFADE_0C00
    case requirements = 0xFADE_0C01
    case codeDirectory = 0xFADE_0C02
    case signature = 0xFADE_0CC0
    case entitlements = 0xFADE_7171
    case binaryEntitlements = 0xFADE_7172
    case message = 0xFADE_0B01

    func wrap(_ content: Data) -> Data {
        var writer = BigEndianWriter()
        writer.put(rawValue)
        writer.put(UInt32(8 + content.count))
        writer.put(content)
        return writer.bytes
    }

    static func read(_ data: Data, at offset: Int = 0) -> Data? {
        data.bigEndian(at: offset + 4).flatMap { data.part(offset, Int($0)) }
    }
}

enum Slot: UInt32 {
    case codeDirectory = 0
    case info = 1
    case requirements = 2
    case resources = 3
    case entitlements = 5
    case binaryEntitlements = 7
    case message = 0x10000
}

struct CodeSignature {
    static let adHoc: UInt32 = 0x2

    private(set) var blobs: [UInt32: Data] = [:]

    init?(_ data: Data) {
        guard data.bigEndian(at: 0) == Blob.signature.rawValue, let count = data.bigEndian(at: 8), count < 64 else { return nil }
        for index in 0..<Int(count) {
            guard let slot = data.bigEndian(at: 12 + index * 8), let offset = data.bigEndian(at: 16 + index * 8), let blob = Blob.read(data, at: Int(offset)) else { return nil }
            blobs[slot] = blob
        }
        guard blobs[Slot.codeDirectory.rawValue]?.bigEndian(at: 0) == Blob.codeDirectory.rawValue else { return nil }
    }

    init?(of code: URL) {
        guard let data = try? MachO(code).embeddedSignature() else { return nil }
        self.init(data)
    }

    subscript(slot: Slot) -> Data? { blobs[slot.rawValue] }

    private var directory: Data { self[.codeDirectory] ?? Data() }

    var codeHash: Data { Self.codeHash(of: directory) }

    var identifier: String? { text(at: 20) }

    var team: String? {
        guard let version = directory.bigEndian(at: 8), version >= CodeDirectory.versionWithTeam else { return nil }
        return text(at: 48)
    }

    var certificates: [Certificate] {
        guard let message = self[.message]?.dropFirst(8), !message.isEmpty else { return [] }
        return SignedMessage.certificates(in: Data(message))
    }

    var entitlements: [String: Any]? {
        guard let content = self[.entitlements]?.dropFirst(8) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: Data(content), format: nil)) as? [String: Any]
    }

    func seals(_ content: Data, as slot: Slot) -> Bool {
        guard let hashes = directory.bigEndian(at: 16), let special = directory.bigEndian(at: 24), slot.rawValue <= special else { return false }
        return directory.part(Int(hashes) - Int(slot.rawValue) * CodeDirectory.hashSize, CodeDirectory.hashSize) == Data(SHA256.hash(data: content))
    }

    private func text(at field: Int) -> String? {
        guard let offset = directory.bigEndian(at: field), offset > 0, Int(offset) < directory.count else { return nil }
        return String(decoding: directory.dropFirst(Int(offset)).prefix { $0 != 0 }, as: UTF8.self)
    }

    static func codeHash(of directory: Data) -> Data {
        Data(SHA256.hash(data: directory)).prefix(20)
    }
}

struct CodeDirectory {
    static let versionWithTeam: UInt32 = 0x20200
    static let version: UInt32 = 0x20400
    static let headerSize = 88
    static let hashSize = 32
    static let pageShift = 12
    static let pageSize = 1 << pageShift
    static let mainProgram: UInt64 = 1

    var identifier: String
    var team: String?
    var code: MachO
    var special: [Slot: Data]

    private var specialCount: Int { Int(special.keys.map(\.rawValue).max() ?? 0) }
    private var pages: Int { Int((code.codeLimit + UInt64(Self.pageSize) - 1) / UInt64(Self.pageSize)) }

    var size: Int {
        Self.headerSize + identifier.utf8.count + 1 + (team.map { $0.utf8.count + 1 } ?? 0) + (specialCount + pages) * Self.hashSize
    }

    func blob(pageHashes: Data) -> Data {
        let identifierOffset = Self.headerSize
        let teamOffset = identifierOffset + identifier.utf8.count + 1
        let hashes = size - pages * Self.hashSize
        var writer = BigEndianWriter()
        writer.put(Blob.codeDirectory.rawValue)
        writer.put(UInt32(size))
        writer.put(Self.version)
        writer.put(team == nil ? CodeSignature.adHoc : 0)
        writer.put(UInt32(hashes))
        writer.put(UInt32(identifierOffset))
        writer.put(UInt32(specialCount))
        writer.put(UInt32(pages))
        writer.put(UInt32(code.codeLimit))
        writer.put(UInt8(Self.hashSize))
        writer.put(UInt8(2))
        writer.put(UInt8(0))
        writer.put(UInt8(Self.pageShift))
        writer.put(UInt32(0))
        writer.put(UInt32(0))
        writer.put(team == nil ? 0 : UInt32(teamOffset))
        writer.put(UInt32(0))
        writer.put(UInt64(0))
        writer.put(code.text?.fileOffset ?? 0)
        writer.put(code.text?.fileSize ?? 0)
        writer.put(code.isProgram ? Self.mainProgram : 0)
        writer.put(Data(identifier.utf8) + [0])
        if let team { writer.put(Data(team.utf8) + [0]) }
        for number in stride(from: specialCount, to: 0, by: -1) {
            let content = Slot(rawValue: UInt32(number)).flatMap { special[$0] }
            writer.put(content.map { Data(SHA256.hash(data: $0)) } ?? Data(count: Self.hashSize))
        }
        writer.put(pageHashes)
        return writer.bytes
    }
}
