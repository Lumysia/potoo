import Foundation
import PotooInterface

/// Everything a build host keeps, and taking it away again. In a builds folder the person chose,
/// only the names the host gives its own files are ever deleted.
public struct HostData: Sendable {
    public static let buildItems = ["host.sqlite", "host.sqlite-wal", "host.sqlite-shm", "sources", "chunks", "snapshots", "staged", "jobs", "incoming"]
    public static let engineItems = ["nxnative", "macnative", "s2arm", "engines", "engines-removed", "nxnative-shaders.json"]
    static let lock = "in-use.json"

    let home: URL
    let output: URL
    let tools: [URL]
    let volumes: URL

    public init(home: URL, output: URL, tools: [URL], volumes: URL = FolderPresence.volumes) {
        self.home = home
        self.output = output
        self.tools = tools
        self.volumes = volumes
    }

    #if os(macOS)
    public static var ofApp: HostData {
        let settings = (try? LocalHostSettings.stored.read()) ?? LocalHostSettings()
        return HostData(home: LocalHostSettings.home, output: settings.outputFolder, tools: AppBundle.hostToolFolders.map { FileManager.default.homeDirectoryForCurrentUser.appending(path: $0, directoryHint: .isDirectory) })
    }
    #endif

    public var isRunning: Bool { HostRunFile(home: home).isHeld }

    public var exists: Bool { GamesFolder.exists(settingsFile) }

    public func contents() -> HostContents {
        HostContents(
            engines: size(of: tools + items(Self.engineItems)),
            settings: size(of: homeItems),
            builds: isOutputConnected ? size(of: items(Self.buildItems)) : nil
        )
    }

    /// The settings go last, so a removal that was cut short can be asked for again.
    public func remove(builds: Bool) throws(Reason) {
        if isRunning || HostRunFile(builds: output).isHeld { throw Reason.buildsFolderInUse.with(["folder": output.path]) }
        if isOutputConnected {
            for item in items(Self.engineItems + (builds ? Self.buildItems.reversed() : []) + [Self.lock]) { try GamesFolder.remove(item) }
        }
        for tool in tools { try GamesFolder.remove(tool) }
        for item in homeItems where item.lastPathComponent != LocalHostSettings.fileName { try GamesFolder.remove(item) }
        if isInHome, (try? GamesFolder.isFree(output)) == true { try GamesFolder.remove(output) }
        try GamesFolder.remove(settingsFile)
        if (try? GamesFolder.isFree(home)) == true { try GamesFolder.remove(home) }
    }

    private var settingsFile: URL { home.appending(path: LocalHostSettings.fileName) }

    private var isInHome: Bool { GameFolderList.covers(home.path, output.path) }

    private var isOutputConnected: Bool { FolderPresence.of(output, volumes: volumes) != .disconnected }

    private var homeItems: [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.map { home.appending(path: $0) }.filter { !GameFolderList.covers($0.path, output.path) }
    }

    /// None where no host has worked, so a folder that only happens to use the same names is safe.
    private func items(_ names: [String]) -> [URL] {
        guard [Self.lock, "host.sqlite"].contains(where: { GamesFolder.exists(output.appending(path: $0)) }) else { return [] }
        return names.map { output.appending(path: $0) }
    }

    private func size(of items: [URL]) -> Int64 {
        items.filter(GamesFolder.exists).reduce(0) { $0 + ((try? FolderCopy.size(of: $1)) ?? 0) }
    }
}
