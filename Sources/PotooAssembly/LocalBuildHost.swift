#if os(macOS)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBurrow
import PotooInterface
import PotooSystem
import ServiceManagement

actor LocalBuildHost: ThisMacHost {
    static let agentPlist = AppBundle.identifier + ".build-host.plist"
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
        if let card = Self.card(), let host = PersonID(card.person) {
            let relation = await MainActor.run { burrow.friends.directory.person(host)?.relation }
            if relation == .requestReceived { await welcome(host) }
        }
    }

    func disconnect() {
        follower?.cancel()
        follower = nil
        burrow = nil
    }

    func state() async -> ThisMacHostState {
        guard LocalHostSettings.stored.exists else { return .off }
        switch Self.agent.status {
        case .enabled: return .on(card: Self.card())
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    func turnOn() async throws(Reason) {
        guard let burrow else { throw .noOnlineIdentity }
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
        try LocalHostSettings.stored.change(from: LocalHostSettings()) { $0.program = nil }
    }

    func restart() async throws(Reason) {
        try await change("restart-build-host", restarting: true) { _ in }
    }

    func started() async -> Date? {
        guard case .on = await state() else { return nil }
        return HostRunFile(home: LocalHostSettings.home).started()
    }

    func folders() async -> HostFolders {
        let settings = (try? LocalHostSettings.stored.read()) ?? LocalHostSettings()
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
        do throws(Reason) {
            _ = try LocalHostSettings.stored.read()
        } catch {
            return error
        }
        return Self.report()?.problem
    }

    func engines() async -> [HostEngine] {
        Self.report()?.engines ?? []
    }

    func setting(for engine: EngineID) async -> EngineSwitch {
        ((try? LocalHostSettings.stored.read()) ?? LocalHostSettings()).setting(for: engine, in: LocalHostSettings.home)
    }

    func set(_ engine: EngineID, to setting: EngineSwitch) async throws(Reason) {
        try await change("set-engine") { $0.engines = ($0.engines ?? [:]).merging([engine: setting]) { $1 } }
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
        guard case .on = await state() else { return HostActivity() }
        return Self.storedActivity() ?? HostActivity()
    }

    private static func storedActivity() -> HostActivity? {
        guard let data = try? Data(contentsOf: activityFolder.appending(path: HostActivity.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostActivity.self, from: data)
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
        return FolderSignals.stream(directories: [folder])
    }

    func makesPipelineArchives() async -> Bool {
        (try? LocalHostSettings.stored.read())?.pipelineArchives ?? false
    }

    func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        try await change("set-pipeline-archives", restarting: true) { $0.pipelineArchives = on }
    }

    private func change(_ operation: String, restarting: Bool = false, startingIfOff: Bool = false, _ edit: (inout LocalHostSettings) -> Void) async throws(Reason) {
        try LocalHostSettings.stored.change(from: LocalHostSettings(), edit)
        guard restarting, startingIfOff || Self.agent.status == .enabled else { return }
        do {
            guard try await Self.start.start() else { throw Reason.hostNotStarted }
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": operation, "error": String(describing: error)])
        }
    }

    private func welcome(_ person: PersonID) async {
        guard let burrow, Self.card()?.person == person.description else { return }
        try? await burrow.friends.accept(person)
    }

    static var agent: SMAppService { SMAppService.agent(plistName: agentPlist) }

    private static var start: AgentStart { AgentStart(HostAgent()) }

    private static var program: String? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/MacOS/nx2potoo")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return "\(size.int64Value)-\(modified.timeIntervalSince1970)"
    }

    /// The settings and the program the system isn't running yet, nil when it is or shouldn't.
    private static func updated() async throws(Reason) -> (settings: LocalHostSettings, program: String)? {
        guard let settings = try LocalHostSettings.stored.read(), let program else { return nil }
        switch agent.status {
        case .enabled:
            if settings.program == program, await start.isUp() { return nil }
            return (settings, program)
        case .notRegistered, .notFound: return settings.program == nil ? nil : (settings, program)
        default: return nil
        }
    }

    private static func isBuilding() -> Bool {
        guard HostRunFile(home: LocalHostSettings.home).isHeld else { return false }
        return storedActivity()?.isBuilding ?? false
    }

    private static func dropWithoutData() async throws {
        guard try LocalHostSettings.stored.read() == nil, [.enabled, .requiresApproval].contains(agent.status) else { return }
        try await agent.unregister()
        log.note("a host without its data unregistered")
    }

    /// The old host finishes the builds it runs, since registering the new one stops it.
    static func registerUpdatedProgram() async {
        do {
            try await dropWithoutData()
            guard try await updated() != nil else { return }
            await HostActivity.buildsEnd(signals(in: activityFolder), isBuilding: isBuilding)
            guard let (settings, program) = try await updated() else { return }
            guard try await start.start() else { throw Reason.hostNotStarted }
            try LocalHostSettings.stored.change(from: settings) { $0.program = program }
            log.note("the updated app's host registered")
        } catch {
            log.problem("the updated app's host not registered: \(error)")
        }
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
