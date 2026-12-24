import Foundation
import PotooInterface

/// The load commands of one 64-bit little-endian program or library: what a signature covers and
/// where it goes.
struct MachO {
    static let magic: UInt32 = 0xFEED_FACF
    static let universalMagics: Set<UInt32> = [0xCAFE_BABE, 0xCAFE_BABF]
    static let program: UInt32 = 2
    static let headerSize = 32
    static let largestCommands = 1 << 20
    static let segmentCommand: UInt32 = 0x19
    static let signatureCommand: UInt32 = 0x1D
    static let signatureCommandSize = 16
    static let sectionSize = 80
    static let pageSize: UInt64 = 0x4000

    struct Segment {
        var command: Int
        var fileOffset: UInt64
        var fileSize: UInt64
    }

    struct SignaturePlace {
        var command: Int
        var offset: Int
        var size: Int
    }

    let file: URL
    let size: UInt64
    private(set) var header: Data
    private(set) var isProgram = false
    private(set) var text: Segment?
    private(set) var linkedit: Segment?
    private(set) var signature: SignaturePlace?
    private(set) var embeddedInfo: Data?
    private var firstContent = UInt64.max

    static func isCode(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4), let magic = start.number(UInt32.self, at: 0) else { return false }
        return magic == Self.magic || universalMagics.contains(magic.byteSwapped)
    }

    init(_ file: URL) throws(Reason) {
        self.file = file
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            size = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            let start = try handle.read(upToCount: Self.headerSize) ?? Data()
            guard start.number(UInt32.self, at: 0) == Self.magic, let commands = start.number(UInt32.self, at: 20), commands <= Self.largestCommands else {
                throw Self.unreadable(file, "header")
            }
            header = start + (try handle.read(upToCount: Int(commands)) ?? Data())
            guard header.count == Self.headerSize + Int(commands) else { throw Self.unreadable(file, "commands") }
            isProgram = start.number(UInt32.self, at: 12) == Self.program
            try readCommands(handle)
        } catch {
            throw Reason(error)
        }
    }

    private static func unreadable(_ file: URL, _ part: String) -> Reason {
        Reason.damagedFile.with(["code": file.lastPathComponent, "part": part])
    }

    private mutating func readCommands(_ handle: FileHandle) throws {
        guard let count = header.number(UInt32.self, at: 16) else { throw Self.unreadable(file, "header") }
        var offset = Self.headerSize
        for _ in 0..<count {
            guard let kind = header.number(UInt32.self, at: offset), let length = header.number(UInt32.self, at: offset + 4), length >= 8, Int(length) <= header.count - offset else {
                throw Self.unreadable(file, "commands")
            }
            switch kind {
            case Self.segmentCommand: try readSegment(at: offset, length: Int(length), handle)
            case Self.signatureCommand:
                guard let start = header.number(UInt32.self, at: offset + 8), let size = header.number(UInt32.self, at: offset + 12), UInt64(start) + UInt64(size) <= self.size else {
                    throw Self.unreadable(file, "signature")
                }
                signature = SignaturePlace(command: offset, offset: Int(start), size: Int(size))
            default: break
            }
            offset += Int(length)
        }
    }

    private mutating func readSegment(at offset: Int, length: Int, _ handle: FileHandle) throws {
        guard length >= 72, let start = header.number(UInt64.self, at: offset + 40), let size = header.number(UInt64.self, at: offset + 48),
              let sections = header.number(UInt32.self, at: offset + 64), 72 + Int(sections) * Self.sectionSize <= length else { throw Self.unreadable(file, "segment") }
        let segment = Segment(command: offset, fileOffset: start, fileSize: size)
        switch name(at: offset + 8) {
        case "__TEXT": text = segment
        case "__LINKEDIT": linkedit = segment
        default: break
        }
        for index in 0..<Int(sections) {
            let section = offset + 72 + index * Self.sectionSize
            guard let place = header.number(UInt32.self, at: section + 48), let bytes = header.number(UInt64.self, at: section + 40) else { throw Self.unreadable(file, "section") }
            if place > 0 { firstContent = min(firstContent, UInt64(place)) }
            if name(at: section) == "__info_plist", bytes <= Self.largestCommands {
                try handle.seek(toOffset: UInt64(place))
                embeddedInfo = try handle.read(upToCount: Int(bytes))
            }
        }
    }

    private func name(at offset: Int) -> String {
        String(decoding: (header.part(offset, 16) ?? Data()).prefix { $0 != 0 }, as: UTF8.self)
    }

    func embeddedSignature() throws(Reason) -> Data? {
        guard let signature else { return nil }
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(signature.offset))
            return try handle.read(upToCount: signature.size)
        } catch {
            throw Reason(error)
        }
    }

    /// Where the signed bytes end and the signature starts.
    var codeLimit: UInt64 {
        signature.map { UInt64($0.offset) } ?? (size + 15) / 16 * 16
    }

    /// The header of the same code with room for a signature of `length` bytes at `codeLimit`.
    func header(signatureLength length: Int) throws(Reason) -> Data {
        guard let linkedit, linkedit.fileOffset + linkedit.fileSize == size, codeLimit + UInt64(length) <= UInt64(UInt32.max) else { throw Self.unreadable(file, "linkedit") }
        var header = header
        let command: Int
        if let signature {
            command = signature.command
        } else {
            command = header.count
            guard UInt64(command + Self.signatureCommandSize) <= firstContent, let count = header.number(UInt32.self, at: 16), let bytes = header.number(UInt32.self, at: 20) else {
                throw Self.unreadable(file, "no-room")
            }
            header.append(Data(count: Self.signatureCommandSize))
            header.set(Self.signatureCommand, at: command)
            header.set(UInt32(Self.signatureCommandSize), at: command + 4)
            header.set(count + 1, at: 16)
            header.set(bytes + UInt32(Self.signatureCommandSize), at: 20)
        }
        header.set(UInt32(codeLimit), at: command + 8)
        header.set(UInt32(length), at: command + 12)
        let linked = codeLimit + UInt64(length) - linkedit.fileOffset
        header.set((linked + Self.pageSize - 1) / Self.pageSize * Self.pageSize, at: linkedit.command + 32)
        header.set(linked, at: linkedit.command + 48)
        return header
    }
}
