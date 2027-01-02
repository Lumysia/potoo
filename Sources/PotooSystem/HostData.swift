import Foundation
import PotooInterface

/// Everything a build host keeps, and taking it away again. In a builds folder the person chose,
/// only the names the host gives its own files are ever deleted.
public struct HostData: Sendable {
    public static let buildItems = ["host.sqlite", "host.sqlite-wal", "host.sqlite-shm", "sources", "chunks", "snapshots", "staged", "jobs", "incoming"]
    /// What a host kept in its builds folder before it had `EngineFiles`.
    static let engineItems = Array(EngineFiles.items.joined())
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

    public init(of app: HostApp) {
        self.init(home: app.home, output: app.output(of: (try? app.settings.read()) ?? LocalHostSettings()), tools: app.tools.all)
    }

    public var isRunning: Bool { HostRunFile(home: home).isHeld }

    public var exists: Bool { GamesFolder.exists(settingsFile) }

    public func contents() -> HostContents {
        HostContents(
            engines: size(of: tools + [engineFiles] + items(Self.engineItems)),
            settings: size(of: homeItems.filter { $0.lastPathComponent != engineFiles.lastPathComponent }),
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

    private var engineFiles: URL { EngineFolder.files(in: home) }

    private var settingsFile: URL { home.appending(path: LocalHostSettings.fileName) }

    private var isInHome: Bool { GameFolderList.covers(home.path, output.path) }

    private var isOutputConnected: Bool { FolderPresence.of(output, volumes: volumes) != .disconnected }

    private var homeItems: [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.map { home.appending(path: $0) }.filter { !GameFolderList.covers($0.path, output.path) }
    }

    static func hasWorked(in folder: URL) -> Bool {
        [lock, "host.sqlite"].contains { GamesFolder.exists(folder.appending(path: $0)) }
    }

    /// None where no host has worked, so a folder that only happens to use the same names is safe.
    private func items(_ names: [String]) -> [URL] {
        guard Self.hasWorked(in: output) else { return [] }
        return names.map { output.appending(path: $0) }
    }

    private func size(of items: [URL]) -> Int64 {
        items.filter(GamesFolder.exists).reduce(0) { $0 + ((try? FolderCopy.size(of: $1)) ?? 0) }
    }
}
