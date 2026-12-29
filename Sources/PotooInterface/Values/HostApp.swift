import Foundation

/// An app on a Mac that a build host belongs to. Each keeps its host in folders of its own, so
/// both fit on one Mac and removing one leaves the other alone.
public enum HostApp: String, CaseIterable, Sendable {
    case potoo
    /// The small app that is only a build host.
    case buildHost = "build-host"

    public var identifier: String {
        switch self {
        case .potoo: AppBundle.identifier
        case .buildHost: "io.github.potoo-app.potoo-host"
        }
    }

    /// What the system knows the host that runs in the background by.
    public var agent: String { identifier + ".build-host" }

    /// The app's own folder on this Mac.
    public var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(identifier, isDirectory: true)
    }

    /// What the host is whatever it builds: its settings, its engine setups, who it is in Burrow
    /// and its log. Small, and always on the Mac's own disk.
    public var home: URL { folder.appendingPathComponent(Self.homeName, isDirectory: true) }
    public static let homeName = "BuildHost"

    public var settings: StoredFile<LocalHostSettings> { StoredFile(home.appendingPathComponent(LocalHostSettings.fileName)) }

    /// The console keys a person imports into the app.
    public var consoleKeys: URL { LocalHostSettings.consoleKeys(in: folder) }

    /// Where builds go: the folder the person chose, or one in the host's home.
    public func output(of settings: LocalHostSettings) -> URL {
        settings.output.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? home.appendingPathComponent("Builds", isDirectory: true)
    }

    public var tools: HostTools {
        HostTools(caches: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(identifier, isDirectory: true))
    }
}

/// Where a build host keeps the programs its engines need. All of it can be fetched again.
public struct HostTools: Hashable, Sendable {
    public let engines: URL
    /// The home folder MacNativeGames' tools run with.
    public let macNative: URL

    public init(caches: URL) {
        engines = caches.appendingPathComponent("engine-tools", isDirectory: true)
        macNative = caches.appendingPathComponent("macnative", isDirectory: true)
    }

    public var all: [URL] { [engines, macNative] }
}
