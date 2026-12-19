import Foundation

extension URL {
    /// The path with the home folder written as `~`, as Finder and System Settings show it.
    var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
