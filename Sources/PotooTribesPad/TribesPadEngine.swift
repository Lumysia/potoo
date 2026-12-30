import Foundation
import PotooGameApps
import PotooInterface

package struct TribesPadEngine: GameAppEngine {
    package let id: EngineID = .tribesPad
    package let minimumOS = OSVersion(26)
    package let capabilities: Set<Capability> = [.localWireless, .sharing]

    package init() {}

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try TribesPadApp(in: install, title: title)
    }

    package func home(_ name: String, title: URL) -> any GameAppHome { TribesPadHome(title: title) }

    package func join(_ room: GameRoom) throws(Reason) -> any GameAppRoom { try GameLANRoom(room) }

    package func saveKinds(in install: URL) -> Set<SaveKind> { [.player] }

    package func caches(title: URL) -> [URL] { [] }
}
