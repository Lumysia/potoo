import Crypto
import CryptoExtras
import Foundation

/// The AES modes a console's content archives use, built on swift-crypto's block function.
enum BlockCipher {
    static let blockSize = 16

    static func decrypt(_ block: [UInt8], key: SymmetricKey) throws -> [UInt8] {
        var block = block
        try AES.inversePermute(&block, key: key)
        return block
    }

    static func encrypt(_ block: [UInt8], key: SymmetricKey) throws -> [UInt8] {
        var block = block
        try AES.permute(&block, key: key)
        return block
    }

    enum Direction { case encrypt, decrypt }

    /// XTS over whole sectors as the console does it: the tweak is the sector number written
    /// big-endian, unlike the little-endian tweak of the standard.
    static func xts(_ data: [UInt8], keys: (data: SymmetricKey, tweak: SymmetricKey), sectorSize: Int, firstSector: UInt64 = 0, _ direction: Direction) throws -> [UInt8] {
        precondition(data.count.isMultiple(of: sectorSize) && sectorSize.isMultiple(of: blockSize))
        var output = data
        for sector in 0..<(data.count / sectorSize) {
            var number = firstSector + UInt64(sector)
            var tweak = [UInt8](repeating: 0, count: blockSize)
            for index in stride(from: blockSize - 1, through: 0, by: -1) {
                tweak[index] = UInt8(truncatingIfNeeded: number)
                number >>= 8
            }
            tweak = try encrypt(tweak, key: keys.tweak)
            for offset in stride(from: sector * sectorSize, to: (sector + 1) * sectorSize, by: blockSize) {
                var block = Array(output[offset..<offset + blockSize])
                for index in 0..<blockSize { block[index] ^= tweak[index] }
                block = try direction == .encrypt ? encrypt(block, key: keys.data) : decrypt(block, key: keys.data)
                for index in 0..<blockSize { output[offset + index] = block[index] ^ tweak[index] }
                var carry: UInt8 = 0
                for index in 0..<blockSize {
                    let next = tweak[index] >> 7
                    tweak[index] = tweak[index] << 1 | carry
                    carry = next
                }
                if carry != 0 { tweak[0] ^= 0x87 }
            }
        }
        return output
    }

    /// Counter mode from a byte offset that is a multiple of the block size: the counter's upper
    /// half is the section's own, its lower half the block number of the offset.
    static func counter(_ data: Data, key: SymmetricKey, upper: [UInt8], offset: UInt64) throws -> Data {
        precondition(upper.count == 8 && offset.isMultiple(of: UInt64(blockSize)))
        var counter = upper
        let block = offset / UInt64(blockSize)
        for shift in stride(from: 56, through: 0, by: -8) { counter.append(UInt8(truncatingIfNeeded: block >> UInt64(shift))) }
        return try AES._CTR.encrypt(data, using: key, nonce: AES._CTR.Nonce(nonceBytes: counter))
    }
}
