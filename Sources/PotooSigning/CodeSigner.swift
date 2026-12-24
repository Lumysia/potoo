import Crypto
import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Signs one program or library. The signed code is always a new file: the system refuses pages of
/// a file that was mapped writable, and remembers what it knew of the old one.
struct CodeSigner {
    static let blockSize = 1 << 22

    let identity: SigningIdentity?
    let time: Date

    func sign(_ file: URL, identifier: String, info: Data? = nil, resources: Data? = nil) throws(Reason) {
        let code = try MachO(file)
        let old = try code.embeddedSignature().flatMap(CodeSignature.init)
        let requirements = identity.map { Requirement.designated(identifier: identifier, signer: $0.certificate.name) } ?? Requirement.none
        var special: [Slot: Data] = [.requirements: requirements]
        special[.info] = info ?? code.embeddedInfo
        special[.resources] = resources
        if code.isProgram {
            special[.entitlements] = old?[.entitlements]
            special[.binaryEntitlements] = old?[.binaryEntitlements]
        }
        let directory = CodeDirectory(identifier: identifier, team: identity.map { $0.certificate.team ?? "" }, code: code, special: special)
        let embedded = [Slot.requirements, .entitlements, .binaryEntitlements].compactMap { slot in special[slot].map { (slot, $0) } }
        let message = identity.map { $0.chain.reduce($0.certificate.bytes.count) { $0 + $1.bytes.count } + SignedMessage.overhead } ?? 0
        let room = (12 + (embedded.count + 2) * 8 + directory.size + embedded.reduce(0) { $0 + $1.1.count } + 8 + message + 15) / 16 * 16
        let header = try code.header(signatureLength: room)

        let signed = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        do {
            let hashes = try Self.copy(code, header: header, to: signed)
            let blob = directory.blob(pageHashes: hashes)
            let cms = try identity.map { try SignedMessage.sign(blob, by: $0, at: time) } ?? Data()
            var signature = Self.signature([(.codeDirectory, blob)] + embedded + [(.message, Blob.message.wrap(cms))])
            guard signature.count <= room else { throw Reason.signingFailed.with(["phase": "signature-size"]) }
            signature.append(Data(count: room - signature.count))
            let handle = try FileHandle(forWritingTo: signed)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: signature)
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] ?? 0o755
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: signed.path)
            guard rename(signed.path, file.path) == 0 else { throw Self.failed("rename") }
        } catch {
            try? FileManager.default.removeItem(at: signed)
            throw error as? Reason ?? Reason.signingFailed.with(["error": String(describing: error)])
        }
    }

    private static func failed(_ call: String) -> Reason {
        errno == ENOSPC ? .notEnoughSpace : Reason.signingFailed.with(["call": call, "errno": String(errno)])
    }

    private static func signature(_ blobs: [(Slot, Data)]) -> Data {
        var index = BigEndianWriter()
        var content = Data()
        index.put(UInt32(blobs.count))
        for (slot, blob) in blobs {
            index.put(slot.rawValue)
            index.put(UInt32(12 + blobs.count * 8 + content.count))
            content.append(blob)
        }
        return Blob.signature.wrap(index.bytes + content)
    }

    /// Copies the code up to its limit under the new header and returns the hash of every page.
    private static func copy(_ code: MachO, header: Data, to target: URL) throws -> Data {
        let source = open(code.file.path, O_RDONLY)
        guard source >= 0 else { throw failed("open") }
        defer { close(source) }
        let output = open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o700)
        guard output >= 0 else { throw failed("create") }
        defer { close(output) }
        let block = UnsafeMutableRawBufferPointer.allocate(byteCount: blockSize, alignment: 16)
        defer { block.deallocate() }
        var hashes = Data()
        var done: UInt64 = 0
        while done < code.codeLimit {
            let length = Int(min(UInt64(blockSize), code.codeLimit - done))
            var filled = 0
            while filled < length {
                let count = read(source, block.baseAddress! + filled, length - filled)
                guard count >= 0 else { throw failed("read") }
                if count == 0 { break }
                filled += count
            }
            guard filled == length || code.signature == nil && length - filled < 16 else { throw Reason.damagedFile.with(["code": code.file.lastPathComponent]) }
            if filled < length { memset(block.baseAddress! + filled, 0, length - filled) }
            if done == 0 { header.copyBytes(to: block) }
            for page in stride(from: 0, to: length, by: CodeDirectory.pageSize) {
                let bytes = UnsafeRawBufferPointer(rebasing: block[page..<min(page + CodeDirectory.pageSize, length)])
                SHA256.hash(data: bytes).withUnsafeBytes { hashes.append(contentsOf: $0) }
            }
            var written = 0
            while written < length {
                let count = write(output, block.baseAddress! + written, length - written)
                guard count > 0 else { throw failed("write") }
                written += count
            }
            done += UInt64(length)
        }
        return hashes
    }
}
