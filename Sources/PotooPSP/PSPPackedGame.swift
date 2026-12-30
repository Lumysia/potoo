import Foundation
import PotooInterface

/// A whole game out of its `.pkg`.
package struct PSPPackedGame {
    package static let ending = "pbp"
    private static let name = "EBOOT.PBP"

    package let file: URL
    /// The folder of the files that lay beside it; nil when there were none.
    package let beside: URL?

    /// Takes the game out of `folder`, where the `.pkg` was unpacked, and puts it next to it.
    package init(in folder: URL) throws(Reason) {
        file = folder.appendingPathExtension(Self.ending)
        do {
            try FileManager.default.moveItem(at: folder.appending(path: Self.name), to: file)
            beside = try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty ? nil : folder
        } catch {
            throw Reason(error)
        }
    }
}
