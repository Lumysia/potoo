import Foundation
import PotooInterface

/// The kinds of save a game's control data asks the console to make room for.
enum SaveKinds {
    private static let playerSize = 0x3080
    private static let deviceSize = 0x3090

    /// A game that tells nothing keeps a save per player, as most do.
    static func read(_ control: Data) -> Set<SaveKind> {
        var kinds: Set<SaveKind> = []
        if size(in: control, at: playerSize) > 0 { kinds.insert(.player) }
        if size(in: control, at: deviceSize) > 0 { kinds.insert(.device) }
        return kinds.isEmpty ? [.player] : kinds
    }

    private static func size(in control: Data, at offset: Int) -> UInt64 {
        guard control.count >= offset + 8 else { return 0 }
        return control.dropFirst(offset).prefix(8).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}
