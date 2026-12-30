import Foundation
import PotooInterface

/// The one framework on a device that PSP games play with, besides those that come with a game.
package protocol PSPSharedEngine: Sendable {
    /// Where it lies, or will once `ready` has got it.
    var framework: URL { get }
    var version: String { get }
    /// Whether it needs this device's signature before the app may load it.
    var isSignedHere: Bool { get }
    /// Gets it if it isn't here yet and leaves it so that the app can load it.
    func ready() async throws(Reason) -> URL
}
