import ArgumentParser
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooSystem
import Synchronization

/// Keeps a serving host in step with its game folders and its owner: reads the folders at start
/// and again whenever something in them changes, a drive comes or goes, or the app changes the
/// list, sends the friends the new catalog, carries out the owner's answers about people, and
/// writes the app what it found and who is asking.
struct GameFolderFollower {
    let service: BuildService
    let server: BuildHostServer
    let places: HostPlaces
    let report: ReportFile

    func run(_ games: [String]) async {
        var games = games
        let orders = places.home.appending(path: HostOrder.folderName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: orders, withIntermediateDirectories: true)
        let people = Task {
            report.write(await server.people())
            for await _ in server.peopleChanges { report.write(await server.people()) }
        }
        defer { people.cancel() }
        while !Task.isCancelled {
            let folders = games.map { URL(filePath: $0, directoryHint: .isDirectory) }
            #if os(macOS)
            let signals = FolderSignals(trees: folders.filter { FolderPresence.of($0) == .connected }, directories: [places.home, places.output, orders] + folders.compactMap(Self.nearestFolder(above:)))
            #endif
            await take(orders)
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
            if places.settings != nil {
                do {
                    if let settings = try LocalHostSettings.stored.read() { games = settings.gameFolders }
                } catch {
                    BuildHostServer.log("settings not read: \(error)")
                }
            }
            #else
            return
            #endif
        }
    }

    /// Carries out every order the owner's app left, oldest first, and removes each once done.
    private func take(_ orders: URL) async {
        let files = (try? FileManager.default.contentsOfDirectory(at: orders, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }) {
            if let data = try? Data(contentsOf: file), let order = try? JSONDecoder().decode(HostOrder.self, from: data) {
                await server.carryOut(order)
            }
            try? FileManager.default.removeItem(at: file)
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
    private let written = Mutex(HostReport())

    init(url: URL) {
        self.url = url
    }

    /// True when the report said something new.
    @discardableResult
    func write(_ folders: [GameFolderReport]) -> Bool {
        change { $0.folders = folders }
    }

    @discardableResult
    func write(_ people: [HostPerson]) -> Bool {
        change { $0.people = people }
    }

    @discardableResult
    func write(problem: Reason?) -> Bool {
        change { $0.problem = problem }
    }

    private func change(_ edit: (inout HostReport) -> Void) -> Bool {
        written.withLock { written in
            var report = written
            edit(&report)
            guard report != written || !FileManager.default.fileExists(atPath: url.path), let data = try? JSONEncoder().encode(report) else { return false }
            try? data.write(to: url, options: .atomic)
            written = report
            return true
        }
    }
}

/// Writes what the host is doing for the app beside it, into a folder of its own so that a
/// build's progress, which changes every second, wakes nobody who follows the host's home.
struct ActivityFile {
    let server: BuildHostServer
    let service: BuildService
    let home: URL

    func run() async {
        let folder = home.appending(path: HostActivity.folderName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: HostActivity.fileName)
        let storeFile = folder.appending(path: HostStoreIndex.fileName)
        var written: HostActivity?
        var writtenStore: HostStoreIndex?
        let awake = SleepHold(reason: "Building games for friends' devices")
        await write()
        for await _ in service.activityChanges { await write() }

        func write() async {
            let activity = await server.activity()
            awake.set(activity.paused == nil && activity.jobs.contains { $0.state.isOpen })
            if let store = try? await service.storeIndex(), store != writtenStore, let data = try? JSONEncoder().encode(store) {
                try? data.write(to: storeFile, options: .atomic)
                writtenStore = store
            }
            guard activity != written, let data = try? JSONEncoder().encode(activity) else { return }
            try? data.write(to: file, options: .atomic)
            written = activity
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
