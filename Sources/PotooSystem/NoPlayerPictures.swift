import Foundation
import PotooInterface

/// For a run with no screen to draw on, as a tool beside the app: no pictures.
public struct NoPlayerPictures: PlayerPictures {
    public init() {}

    public func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data? { nil }

    public func ringed(_ jpeg: Data, ring: String) async -> Data? { nil }
}
