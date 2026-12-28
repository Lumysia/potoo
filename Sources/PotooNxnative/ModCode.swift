import Foundation
import PotooInterface

/// The code modules a mod adds beside the game's own, as a build carries them.
public enum ModCode {
    public static let folder = "plugins"

    public static func isPlugin(_ name: String) -> Bool {
        guard name.hasPrefix("subsdk") else { return false }
        let number = name.dropFirst(6)
        return !number.isEmpty && name.count < 16 && number.allSatisfy(\.isNumber)
    }
}
