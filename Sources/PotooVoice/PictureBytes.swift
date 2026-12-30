import BurrowCore
import Foundation
import PotooBurrow

/// How a picture travels. A whole one carries its codec and parameter sets, so watching can begin at any of them.
enum PictureBytes {
    static func pack(_ picture: SharedPicture) -> Data {
        guard picture.isWhole else { return picture.bytes }
        var bytes = Data([picture.codec.rawValue, UInt8(picture.parameterSets.count)])
        for set in picture.parameterSets {
            bytes.append(UInt8(truncatingIfNeeded: set.count >> 8))
            bytes.append(UInt8(truncatingIfNeeded: set.count))
            bytes.append(set)
        }
        return bytes + picture.bytes
    }

    /// Nil for a picture that can't be shown: before the first whole one, or malformed.
    static func unpack(_ picture: GamePicture, after last: SharedPicture?) -> SharedPicture? {
        guard picture.isWhole else {
            return last.map { SharedPicture(codec: $0.codec, parameterSets: $0.parameterSets, isWhole: false, bytes: picture.bytes) }
        }
        var rest = picture.bytes[...]
        guard let codec = rest.popFirst().flatMap(PictureCodec.init), let count = rest.popFirst() else { return nil }
        var sets: [Data] = []
        for _ in 0..<count {
            guard let high = rest.popFirst(), let low = rest.popFirst() else { return nil }
            let length = Int(high) << 8 | Int(low)
            guard length > 0, rest.count >= length else { return nil }
            sets.append(Data(rest.prefix(length)))
            rest = rest.dropFirst(length)
        }
        guard !sets.isEmpty, !rest.isEmpty else { return nil }
        return SharedPicture(codec: codec, parameterSets: sets, isWhole: true, bytes: Data(rest))
    }
}

/// What a share says about itself to everyone in the call.
struct ShareDetails: Codable, Hashable {
    var title: String
    var name: String

    /// A long name is cut to what Burrow carries.
    var bytes: Data {
        var details = self
        while true {
            guard let bytes = try? JSONEncoder().encode(details) else { return Data() }
            if bytes.count <= Limits.shareDetailsBytes || details.name.isEmpty { return bytes }
            details.name.removeLast()
        }
    }
}
