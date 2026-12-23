import Foundation
import PotooInterface

public struct NoPlayerPictures: PlayerPictures {
    public init() {}

    public func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data? { nil }

    public func ringed(_ jpeg: Data, ring: String) async -> Data? { nil }
}
