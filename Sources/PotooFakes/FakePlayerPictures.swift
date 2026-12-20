import Foundation
import PotooInterface

/// Pictures as bytes that name what was drawn, so a test can see which picture went where.
public struct FakePlayerPictures: PlayerPictures {
    public init() {}

    public func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data? {
        Self.bytes(of: avatar, side: side)
    }

    public func ringed(_ jpeg: Data, ring: String) async -> Data? {
        jpeg + Data(" ring \(ring)".utf8)
    }

    public static func bytes(of avatar: PlayerAvatar, side: Int) -> Data {
        Data("picture \(avatar.animal) \(avatar.color) \(side)".utf8)
    }
}
