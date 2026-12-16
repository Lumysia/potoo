import Crypto
import Foundation

/// An amiibo as a game's reader takes it: the raw image of the figure's tag. The engine reads
/// only the tag's serial number and the figure's id from it, both stored in the clear, so an
/// image made here from a figure's id reads as that figure; no tag is copied.
enum AmiiboDump {
    static let size = 540
    static let sizes = 520...4096
    static let figureRange = 0x54..<0x5C
    private static let container: [UInt8] = [0xF1, 0x10, 0xFF, 0xEE]

    /// The id of the figure an image is of, as 16 hex digits; nil when the bytes are no amiibo.
    static func figure(of image: Data) -> String? {
        let bytes = Array(image.prefix(figureRange.upperBound))
        guard sizes.contains(image.count), bytes.count == figureRange.upperBound, Array(bytes[0x0C..<0x10]) == container, bytes[0x5B] == 0x02 else { return nil }
        return bytes[figureRange].map { String(format: "%02x", $0) }.joined()
    }

    /// An image for a figure. The serial number comes from the figure's id, so the same figure
    /// is the same amiibo on every device and whatever a game remembers about it stays with it.
    static func make(figure id: String) -> Data? {
        let digits = Array(id.lowercased())
        guard digits.count == 16, digits.allSatisfy(\.isHexDigit), id.lowercased().hasSuffix("02") else { return nil }
        let figure = stride(from: 0, to: 16, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
        let digest = Array(SHA256.hash(data: Data("potoo-amiibo:\(id.lowercased())".utf8)))
        let serial: [UInt8] = [0x04] + digest.prefix(6)
        var image = [UInt8](repeating: 0, count: size)
        image.replaceSubrange(0..<3, with: serial[0..<3])
        image[3] = 0x88 ^ serial[0] ^ serial[1] ^ serial[2]
        image.replaceSubrange(4..<8, with: serial[3..<7])
        image[8] = serial[3] ^ serial[4] ^ serial[5] ^ serial[6]
        image[9] = 0x48
        image.replaceSubrange(0x0A..<0x0C, with: [0x0F, 0xE0])
        image.replaceSubrange(0x0C..<0x10, with: container)
        image.replaceSubrange(0x10..<0x13, with: [0xA5, 0x01, 0x02])
        image.replaceSubrange(figureRange, with: figure)
        return Data(image)
    }
}
