#if os(macOS)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBurrow
import PotooInterface
import PotooSystem
import ServiceManagement

/// This Mac as a build host: the app's own nx2potoo runs as a launch agent of the app, reading
/// the game folders and building in the folder the person chose with the person as owner, and
/// the app takes the host's friend request itself, so nobody edits a file or types a code.
actor LocalBuildHost: ThisMacHost {
    static let agentPlist = "io.github.lumysia.potoo.build-host.plist"
    static let engineSetup = "nxnative.json"
    private static let log = Log("build-host")

    var burrow: Burrow?
    var follower: Task<Void, Never>?

    func connect(_ burrow: Burrow) async {
        self.burrow = burrow
        let events = burrow.events()
        follower = Task { [weak self] in
            for await event in events {
                guard case .friendRequestReceived(let introduction) = event else { continue }
                await self?.welcome(introduction.person)
            }
        }
        if let card = Self.card(), let host = BurrowCore.PersonID(card.person) {
            let relation = await MainActor.run { burrow.friends.directory.person(host)?.relation }
            if relation == .requestReceived { await welcome(host) }
        }
    }

    /// Stops following the player's Burrow when their part of the app closes; the agent keeps
    /// serving the owner it has.
    func disconnect() {
        follower?.cancel()
        follower = nil
        burrow = nil
    }

    func state() async -> ThisMacHostState {
        guard Self.settings() != nil else { return .off }
        switch Self.agent.status {
        case .enabled: return .on(card: Self.card())
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    func turnOn() async throws(Reason) {
        guard let burrow else { throw .noOnlineIdentity }
        guard FileManager.default.fileExists(atPath: LocalHostSettings.home.appending(path: Self.engineSetup).path) else { throw .engineNotSetUp }
        let owner: Invite
        do {
            owner = try await burrow.friends.makeInvite(uses: 1, validFor: .seconds(7 * 24 * 3600))
        } catch {
            throw Reason(burrow: error)
        }
        try await change("start-build-host", restarting: true, startingIfOff: true) { settings in
            settings.owner = owner.link.absoluteString
            settings.program = Self.program
        }
    }

    func turnOff() async throws(Reason) {
        do {
            try await Self.agent.unregister()
        } catch {
            throw Reason.unexpected.with(["operation": "stop-build-host", "error": String(describing: error)])
        }
    }

    func restart() async throws(Reason) {
        try await change("restart-build-host", restarting: true) { _ in }
    }

    func started() async -> Date? {
        guard case .on = await state() else { return nil }
        return HostRunFile(home: LocalHostSettings.home).started()
    }

    func folders() async -> HostFolders {
        let settings = Self.settings() ?? LocalHostSettings()
        let found = Dictionary((Self.report()?.folders ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let output = settings.outputFolder
        var standing = output
        while FolderPresence.of(standing) != .connected, standing.path != "/" { standing = standing.deletingLastPathComponent() }
        return HostFolders(
            games: settings.gameFolders.map { path in
                let folder = URL(filePath: path, directoryHint: .isDirectory)
                return HostGameFolder(folder: folder, presence: FolderPresence.of(folder), found: found[path])
            },
            output: output,
            outputIsDefault: settings.output == nil,
            outputConnected: FolderPresence.of(output) != .disconnected,
            outputAvailableBytes: FolderPresence.of(output) == .disconnected ? nil : (try? standing.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        )
    }

    func addGameFolders(_ folders: [URL]) async throws(Reason) {
        try await change("add-game-folders") { settings in
            settings.gameFolders = folders.reduce(settings.gameFolders) { GameFolderList.adding($1.path, to: $0) }
        }
    }

    func removeGameFolder(_ folder: URL) async throws(Reason) {
        try await change("remove-game-folder") { settings in
            settings.gameFolders = GameFolderList.removing(folder.path, from: settings.gameFolders)
        }
    }

    func setOutput(_ folder: URL?) async throws(Reason) {
        try await change("set-builds-folder", restarting: true) { settings in
            settings.output = folder.map { GameFolderList.normalized($0.path) }
        }
    }

    func people() async -> [HostPerson] {
        guard case .on = await state() else { return [] }
        return Self.report()?.people ?? []
    }

    func problem() async -> Reason? {
        guard case .on = await state() else { return nil }
        return Self.report()?.problem
    }

    func order(_ order: HostOrder) async throws(Reason) {
        let folder = LocalHostSettings.home.appending(path: HostOrder.folderName, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(order).write(to: folder.appending(path: UUID().uuidString), options: .atomic)
        } catch {
            throw Reason.unexpected.with(["operation": "order-host", "error": String(describing: error)])
        }
    }

    func activity() async -> HostActivity {
        guard case .on = await state(),
              let data = try? Data(contentsOf: Self.activityFolder.appending(path: HostActivity.fileName)),
              let activity = try? JSONDecoder().decode(HostActivity.self, from: data) else { return HostActivity() }
        return activity
    }

    func activityChanges() async -> AsyncStream<Void> {
        Self.signals(in: Self.activityFolder)
    }

    func changes() async -> AsyncStream<Void> {
        Self.signals(in: LocalHostSettings.home)
    }

    private static var activityFolder: URL {
        LocalHostSettings.home.appending(path: HostActivity.folderName, directoryHint: .isDirectory)
    }

    private static func signals(in folder: URL) -> AsyncStream<Void> {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let signals = FolderSignals(directories: [folder])
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let following = Task {
                while !Task.isCancelled {
                    await signals.next()
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in
                following.cancel()
                signals.cancel()
            }
        }
    }

    func makesPipelineArchives() async -> Bool {
        Self.settings()?.pipelineArchives ?? false
    }

    func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        try await change("set-pipeline-archives", restarting: true) { $0.pipelineArchives = on }
    }

    /// Writes the settings with `edit` applied. The running host follows its game folders from
    /// the file; what it reads only when it starts needs `restarting`.
    private func change(_ operation: String, restarting: Bool = false, startingIfOff: Bool = false, _ edit: (inout LocalHostSettings) -> Void) async throws(Reason) {
        var settings = Self.settings() ?? LocalHostSettings()
        edit(&settings)
        do {
            try FileManager.default.createDirectory(at: LocalHostSettings.home, withIntermediateDirectories: true)
            try Self.save(settings)
            if restarting, startingIfOff || Self.agent.status == .enabled {
                try? await Self.agent.unregister()
                try Self.agent.register()
            }
        } catch {
            throw Reason.unexpected.with(["operation": operation, "error": String(describing: error)])
        }
    }

    private func welcome(_ person: BurrowCore.PersonID) async {
        guard let burrow, Self.card()?.person == person.description else { return }
        try? await burrow.friends.accept(person)
    }

    private static var agent: SMAppService { SMAppService.agent(plistName: agentPlist) }

    private static var program: String? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/MacOS/nx2potoo")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return "\(size.int64Value)-\(modified.timeIntervalSince1970)"
    }

    /// Has the system run this app's own host in place of an earlier version's. It needs no
    /// player and no network, so whatever keeps the rest of the app from opening doesn't keep
    /// an old host running.
    static func registerUpdatedProgram() async {
        guard let settings = settings(), agent.status == .enabled, let program, settings.program != program else { return }
        do {
            try? await agent.unregister()
            try agent.register()
            guard var settings = Self.settings() else { return }
            settings.program = program
            try save(settings)
            log.note("the updated app's host registered")
        } catch {
            log.problem("the updated app's host not registered: \(error)")
        }
    }

    private static func save(_ settings: LocalHostSettings) throws {
        try JSONEncoder().encode(settings).write(to: LocalHostSettings.file, options: .atomic)
    }

    private static func settings() -> LocalHostSettings? {
        guard let data = try? Data(contentsOf: LocalHostSettings.file) else { return nil }
        return try? JSONDecoder().decode(LocalHostSettings.self, from: data)
    }

    static func card() -> HostCard? {
        guard let data = try? Data(contentsOf: LocalHostSettings.home.appending(path: HostCard.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostCard.self, from: data)
    }

    private static func report() -> HostReport? {
        guard let data = try? Data(contentsOf: LocalHostSettings.home.appending(path: HostReport.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostReport.self, from: data)
    }
}
#endif
