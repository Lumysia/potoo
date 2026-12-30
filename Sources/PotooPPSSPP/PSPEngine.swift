import Foundation
import PotooGameApps
import PotooInterface
import PotooPSP

package struct PSPEngine: GameAppEngine {
    package let id: EngineID = .ppsspp
    package let minimumOS = OSVersion(26)
    package let capabilities: Set<Capability> = []

    package init() {}

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try PSPApp(in: install, title: title)
    }

    package func home(_ name: String, title: URL) -> any GameAppHome {
        PSPHome(title: title)
    }

    package func saveKinds(in install: URL) -> Set<SaveKind> { [.player] }

    package func caches(title: URL) -> [URL] {
        let home = PSPHome(title: title)
        let players = (try? FileManager.default.contentsOfDirectory(atPath: home.saves.path)) ?? []
        return players.map { home.memory(of: $0).appendingPathComponent("PSP/SYSTEM/CACHE", isDirectory: true) }
    }
}
