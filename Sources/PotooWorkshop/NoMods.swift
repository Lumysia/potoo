import Foundation
import PotooInterface

/// The layout of a game whose platform has no mods here.
struct NoMods: ModLayout {
    func mods(in folder: URL) -> [FoundMod] { [] }
    func contents(of mod: URL) -> ModContents { ModContents(parts: []) }
}
