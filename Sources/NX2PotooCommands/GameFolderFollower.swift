import ArgumentParser
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooSystem
import Synchronization

/// Keeps a serving host in step with its game folders: reads them at start and again whenever
/// something in them changes, a drive comes or goes, or the app changes the list, then sends
/// the friends the new catalog and writes the app what it found.
struct GameFolderFollower {
    let service: BuildService
    let server: BuildHostServer
    let places: HostPlaces

    func run(_ games: [String]) async {
        var games = games
        let report = ReportFile(url: places.home.appending(path: HostReport.fileName))
        while !Task.isCancelled {
            let folders = games.map { URL(filePath: $0, directoryHint: .isDirectory) }
            #if os(macOS)
            let signals = FolderSignals(trees: folders.filter { FolderPresence.of($0) == .connected }, directories: [places.home, places.output] + folders.compactMap(Self.nearestFolder(above:)))
            #endif
            do {
                let found = try await service.scan(folders) { report.write($0) }
                await server.catalogChanged()
                if report.write(found) {
                    BuildHostServer.log("game folders: \(found.map(\.games).reduce(0, +)) games in \(found.map(\.files).reduce(0, +)) files, \(folders.count) folders")
                    try await service.findBanners()
                    await server.catalogChanged()
                }
            } catch {
                BuildHostServer.log("game folders not read: \(error)")
            }
            #if os(macOS)
            await signals.next()
            signals.cancel()
            guard FolderPresence.of(places.output) == .connected else {
                BuildHostServer.log("the builds folder went away; starting again to wait for it")
                Foundation.exit(EX_TEMPFAIL)
            }
            if places.settings != nil, let data = try? Data(contentsOf: LocalHostSettings.file), let settings = try? JSONDecoder().decode(LocalHostSettings.self, from: data) {
                games = settings.gameFolders
            }
            #else
            return
            #endif
        }
    }

    /// For a folder that isn't there, the nearest folder above it that is: where its drive or
    /// the folder itself would appear.
    static func nearestFolder(above folder: URL) -> URL? {
        guard FolderPresence.of(folder) != .connected else { return nil }
        var parent = folder.standardizedFileURL.deletingLastPathComponent()
        while FolderPresence.of(parent) != .connected, parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        return parent
    }
}

/// The host's report file, rewritten only when what it says changes, so writing it never looks
/// like news to whoever follows the folder it is in.
final class ReportFile: Sendable {
    private let url: URL
    private let written = Mutex<[GameFolderReport]?>(nil)

    init(url: URL) {
        self.url = url
    }

    /// True when the report said something new.
    @discardableResult
    func write(_ folders: [GameFolderReport]) -> Bool {
        written.withLock { written in
            guard written != folders, let data = try? JSONEncoder().encode(HostReport(folders: folders)) else { return false }
            try? data.write(to: url, options: .atomic)
            written = folders
            return true
        }
    }
}

extension HostPlaces {
    /// Makes the builds folder, waiting first for its drive when it is on one that isn't
    /// connected: a folder made under the mount point of an absent drive would land on the
    /// Mac's own disk and hide the drive when it returns.
    func waitForOutput() async throws {
        while FolderPresence.of(output) == .disconnected {
            BuildHostServer.log("the builds folder's drive isn't connected; waiting for it")
            #if os(macOS)
            let signals = FolderSignals(directories: [FolderPresence.volumes])
            if FolderPresence.of(output) == .disconnected { await signals.next() }
            signals.cancel()
            #else
            throw ValidationError("the builds folder's drive isn't connected: \(output.path)")
            #endif
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }
}
