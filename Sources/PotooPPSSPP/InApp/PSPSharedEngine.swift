import Foundation
import PotooInterface

/// The one framework on a device that PSP games play with, besides those that came with a game.
package protocol PSPSharedEngine: Sendable {
    /// Where it lies, or will once `ready` has got it.
    var framework: URL { get }
    var version: String { get }
    /// Gets it if it isn't here yet and leaves it so that the app can load it.
    func ready() async throws(Reason) -> URL
}
