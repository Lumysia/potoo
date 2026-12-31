import ArgumentParser
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooSystem
import Synchronization

struct GameFolderFollower {
    /// Reading a big folder takes a while; people get the games found so far this often.
    static let catalogPause: Duration = .seconds(30)

    let service: BuildService
    let server: BuildHostServer
    let places: HostPlaces
    let engines: EngineSetups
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
            let presence = folders.map { FolderPresence.of($0) }
            let signals = FolderSignals(trees: zip(folders, presence).filter { $1 == .connected }.map(\.0), directories: [places.home, places.output, orders] + folders.compactMap(Self.nearestFolder(above:)))
            // What changed before the watch began is seen by nobody else.
            let chosen = chosenFolders() ?? games
            guard chosen == games, folders.map({ FolderPresence.of($0) }) == presence else {
                games = chosen
                signals.cancel()
                continue
            }
            #endif
            await take(orders)
            do {
                let told = Mutex<ContinuousClock.Instant?>(nil)
                let found = try await service.scan(folders) { found in
                    report.write(found)
                    let isDue = told.withLock { last in
                        guard last.map({ ContinuousClock.now - $0 > Self.catalogPause }) ?? true else { return false }
                        last = .now
                        return true
                    }
                    if isDue { await server.catalogChanged() }
                }
                await server.catalogChanged()
                if report.write(found) {
                    BuildHostServer.log("game folders: \(found.map(\.games).reduce(0, +)) games in \(found.map(\.files).reduce(0, +)) files, \(folders.count) folders")
                    try await service.findShopArt()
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
            #else
            return
            #endif
        }
    }

    /// The folders the owner chose in the app; nil for a host without one.
    private func chosenFolders() -> [String]? {
        do {
            return try places.app?.settings.read()?.gameFolders
        } catch {
            BuildHostServer.log("settings not read: \(error)")
            return nil
        }
    }

    private func take(_ orders: URL) async {
        let files = (try? FileManager.default.contentsOfDirectory(at: orders, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }) {
            if let data = try? Data(contentsOf: file), let order = try? JSONDecoder().decode(HostOrder.self, from: data) {
                if order == .checkEngines { engines.checkNow() } else { await server.carryOut(order) }
            }
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func nearestFolder(above folder: URL) -> URL? {
        guard FolderPresence.of(folder) != .connected else { return nil }
        var parent = folder.standardizedFileURL.deletingLastPathComponent()
        while FolderPresence.of(parent) != .connected, parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        return parent
    }
}

final class ReportFile: Sendable {
    private let url: URL
    private let written = Mutex(HostReport())

    init(url: URL) {
        self.url = url
    }

    @discardableResult
    func write(_ folders: [GameFolderReport]) -> Bool {
        change { $0.folders = folders }
    }

    @discardableResult
    func write(_ people: [HostPerson]) -> Bool {
        change { $0.people = people }
    }

    @discardableResult
    func write(_ engines: [HostEngine]) -> Bool {
        change { $0.engines = engines }
    }

    @discardableResult
    func write(_ check: EngineCheck) -> Bool {
        change { $0.engineCheck = check }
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
    /// A folder made under the mount point of an absent drive would land on the Mac's own disk and
    /// hide the drive when it returns.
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

    func holdOutput(_ report: ReportFile) async -> HostRunHold? {
        let use = HostRunFile(builds: output)
        while true {
            if let hold = use.hold(started: Date()) { return hold }
            guard use.isHeld else { return use.hold(started: Date()) }
            if report.write(problem: .buildsFolderInUse.with(["folder": output.path])) {
                BuildHostServer.log("another build host uses the builds folder; waiting for it to stop")
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }
}
