import Crypto
import Foundation

extension Digest {
    /// The SHA-256 of the bytes, in the same form as file digests.
    public static func sha256(of data: Data) -> Digest {
        Digest("sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }
}

extension Collection<ModSelection> {
    /// What a room compares so everyone plays with the same gameplay mods: a digest of each mod's
    /// kind and files, in load order, or nil when there are none. Host, joiners and play sessions
    /// all compute it here. Every mod counts until workshop kinds can say they don't change gameplay.
    public func gameplayDigest() throws(Reason) -> Digest? {
        guard !isEmpty else { return nil }
        return .sha256(of: try Wire.encode(map { GameplayPart(kind: $0.kind, files: $0.files) }))
    }
}

private struct GameplayPart: Encodable {
    var kind: WorkshopKindID
    var files: [Digest]
}
