import Foundation
import PotooInterface

/// Where an engine keeps its things on this device.
package struct EngineFolders: Sendable {
    package var root: URL
    package var caches: URL
    package var screenshots: URL?

    package init(root: URL, caches: URL, screenshots: URL? = nil) {
        self.root = root
        self.caches = caches
        self.screenshots = screenshots
    }

    package var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    package var titles: URL { root.appendingPathComponent("titles", isDirectory: true) }

    package func title(_ title: TitleID) -> URL {
        titles.appendingPathComponent(title.rawValue, isDirectory: true)
    }

    package func cache(of title: TitleID) -> URL {
        caches.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    /// The part of these folders one engine has to itself.
    package func folder(of engine: EngineID) -> URL {
        root.appendingPathComponent(engine.rawValue, isDirectory: true)
    }
}
