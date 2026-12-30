import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

package struct S2ArmEngine: GameAppEngine {
    package let id: EngineID = .s2arm
    package let minimumOS = OSVersion(15)
    package let capabilities: Set<Capability> = [.cheats, .resourceMods, .sharing]

    package init() {}

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try S2ArmGame(in: install, title: title)
    }

    package func home(_ name: String, title: URL) -> any GameAppHome {
        S2ArmHome(title: title)
    }

    package func saveKinds(in install: URL) -> Set<SaveKind> {
        SaveKinds.read(at: install.appendingPathComponent(S2ArmGame.game, isDirectory: true).appendingPathComponent(S2ArmGame.control))
    }

    package func caches(title: URL) -> [URL] {
        [S2ArmHome(title: title).cache]
    }
}
