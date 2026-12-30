import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

package struct MacNativeEngine: GameAppEngine {
    package let id: EngineID = .macNative
    package let minimumOS = OSVersion(26)
    package let capabilities: Set<Capability> = [.sharing]

    private let screenshots: URL?

    package init(screenshots: URL?) {
        self.screenshots = screenshots
    }

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try PlacedPort(in: install, title: title, screenshots: screenshots)
    }

    package func home(_ name: String, title: URL) -> any GameAppHome {
        MacNativeHome(title: title, name: name)
    }

    package func saveKinds(in install: URL) -> Set<SaveKind> {
        SaveKinds.read(at: PlacedPort.folder(in: install).appendingPathComponent(MacNativePort.control))
    }

    package func caches(title: URL) -> [URL] {
        let games = (try? FileManager.default.contentsOfDirectory(at: MacNativeHome(title: title, name: "").shared, includingPropertiesForKeys: nil)) ?? []
        return games.map { $0.appendingPathComponent("shader-cache", isDirectory: true) }
    }
}
