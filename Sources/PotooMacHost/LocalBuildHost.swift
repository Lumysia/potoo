#if os(macOS)
import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import PotooSystem
import ServiceManagement

public actor LocalBuildHost: ThisMacHost {
    static let log = Log("build-host")

    nonisolated let app: HostApp
    var burrow: Burrow?
    var follower: Task<Void, Never>?
    private var starting: Task<Bool, any Error>?

    public init(of app: HostApp) {
        self.app = app
    }

    public func connect(_ burrow: Burrow) async {
        self.burrow = burrow
        let events = burrow.events()
        follower = Task { [weak self] in
            for await event in events {
                guard case .friendRequestReceived(let introduction) = event else { continue }
                await self?.welcome(introduction.person)
            }
        }
        if let card = card(), let host = PersonID(card.person) {
            let relation = await MainActor.run { burrow.friends.directory.person(host)?.relation }
            if relation == .requestReceived { await welcome(host) }
        }
    }

    public func disconnect() {
        follower?.cancel()
        follower = nil
        burrow = nil
    }

    public func state() async -> ThisMacHostState {
        guard app.settings.exists else { return .off }
        switch agent.status {
        case .enabled: return .on(card: card())
        case .requiresApproval: return .needsApproval
        default: return await runsEarlierBuild() ? .on(card: card()) : .off
        }
    }

    public func turnOn() async throws(Reason) {
        let owner = try await invitation()
        try await change("start-build-host", restarting: true, startingIfOff: true) { settings in
            settings.owner = owner
            settings.program = program
        }
    }

    /// The small app has no person of its own; whoever adds its host is allowed there by hand.
    private func invitation() async throws(Reason) -> String? {
        guard app == .potoo else { return nil }
        guard let burrow else { throw .noOnlineIdentity }
        do {
            return try await burrow.friends.makeInvite(uses: 1, validFor: .seconds(7 * 24 * 3600)).link.absoluteString
        } catch {
            throw Reason(burrow: error)
        }
    }

    public func turnOff() async throws(Reason) {
        try app.settings.change(from: LocalHostSettings()) { $0.program = nil }
        try await endAgent()
    }

    /// A start that is under way would register the host again behind this one's back.
    func endAgent() async throws(Reason) {
        starting?.cancel()
        _ = await starting?.result
        await HostAgent(host: self).dropEarlierJobs()
        do {
            if [.enabled, .requiresApproval].contains(agent.status) { try await agent.unregister() }
        } catch {
            throw Reason.unexpected.with(["operation": "stop-build-host", "error": String(describing: error)])
        }
        await start.clearJob()
    }

    private func startAgent() async throws {
        let started = Task { [start] in try await start.start() }
        starting = started
        defer { if starting == started { starting = nil } }
        guard try await started.value else { throw Reason.hostNotStarted }
    }

    public func restart() async throws(Reason) {
        try await change("restart-build-host", restarting: true) { _ in }
    }

    public func started() async -> Date? {
        guard case .on = await state() else { return nil }
        return HostRunFile(home: app.home).started()
    }

    public func folders() async -> HostFolders {
        let settings = (try? app.settings.read()) ?? LocalHostSettings()
        let found = Dictionary((report()?.folders ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let output = app.output(of: settings)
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

    public func addGameFolders(_ folders: [URL]) async throws(Reason) {
        try await change("add-game-folders") { settings in
            settings.gameFolders = folders.reduce(settings.gameFolders) { GameFolderList.adding($1.path, to: $0) }
        }
    }

    public func removeGameFolder(_ folder: URL) async throws(Reason) {
        try await change("remove-game-folder") { settings in
            settings.gameFolders = GameFolderList.removing(folder.path, from: settings.gameFolders)
        }
    }

    public func setOutput(_ folder: URL?) async throws(Reason) {
        try await change("set-builds-folder", restarting: true) { settings in
            settings.output = folder.map { GameFolderList.normalized($0.path) }
        }
    }

    public func people() async -> [HostPerson] {
        guard case .on = await state() else { return [] }
        return report()?.people ?? []
    }

    public func problem() async -> Reason? {
        guard case .on = await state() else { return nil }
        do throws(Reason) {
            _ = try app.settings.read()
        } catch {
            return error
        }
        return report()?.problem
    }

    public func engines() async -> [HostEngine] {
        report()?.engines ?? []
    }

    public func setting(for engine: EngineID) async -> EngineSwitch {
        ((try? app.settings.read()) ?? LocalHostSettings()).setting(for: engine, in: app.home)
    }

    public func set(_ engine: EngineID, to setting: EngineSwitch) async throws(Reason) {
        try await change("set-engine") { $0.engines = ($0.engines ?? [:]).merging([engine: setting]) { $1 } }
    }

    public func engineUpdates() async -> UpdateFrequency {
        (try? app.settings.read())?.engineUpdates ?? .daily
    }

    public func setEngineUpdates(_ frequency: UpdateFrequency) async throws(Reason) {
        try await change("set-engine-updates") { $0.engineUpdates = frequency }
    }

    public func engineCheck() async -> EngineCheck {
        report()?.engineCheck ?? EngineCheck()
    }

    public func order(_ order: HostOrder) async throws(Reason) {
        let folder = app.home.appending(path: HostOrder.folderName, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(order).write(to: folder.appending(path: UUID().uuidString), options: .atomic)
        } catch {
            throw Reason.unexpected.with(["operation": "order-host", "error": String(describing: error)])
        }
    }

    public func activity() async -> HostActivity {
        guard case .on = await state() else { return HostActivity() }
        return storedActivity() ?? HostActivity()
    }

    private func storedActivity() -> HostActivity? {
        guard let data = try? Data(contentsOf: activityFolder.appending(path: HostActivity.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostActivity.self, from: data)
    }

    public func activityChanges() async -> AsyncStream<Void> {
        Self.signals(in: activityFolder)
    }

    public func changes() async -> AsyncStream<Void> {
        Self.signals(in: app.home)
    }

    private var activityFolder: URL {
        app.home.appending(path: HostActivity.folderName, directoryHint: .isDirectory)
    }

    private static func signals(in folder: URL) -> AsyncStream<Void> {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return FolderSignals.stream(directories: [folder])
    }

    public func makesPipelineArchives() async -> Bool {
        (try? app.settings.read())?.pipelineArchives ?? false
    }

    public func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        try await change("set-pipeline-archives", restarting: true) { $0.pipelineArchives = on }
    }

    private func change(_ operation: String, restarting: Bool = false, startingIfOff: Bool = false, _ edit: (inout LocalHostSettings) -> Void) async throws(Reason) {
        try app.settings.change(from: LocalHostSettings(), edit)
        guard restarting else { return }
        if !startingIfOff, agent.status != .enabled {
            guard await runsEarlierBuild() else { return }
        }
        do {
            try await startAgent()
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["operation": operation, "error": String(describing: error)])
        }
    }

    private func welcome(_ person: PersonID) async {
        guard let burrow, card()?.person == person.description else { return }
        try? await burrow.friends.accept(person)
    }

    nonisolated var agent: SMAppService { SMAppService.agent(plistName: app.agent + ".plist") }

    /// After an update the host of the last build runs on until its builds are done.
    private func runsEarlierBuild() async -> Bool {
        guard agent.status != .requiresApproval, (try? app.settings.read())?.program != nil else { return false }
        return await HostAgent(host: self).hasEarlierJob()
    }

    private var start: AgentStart { AgentStart(HostAgent(host: self)) }

    private var program: String? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/MacOS/nx2potoo")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return "\(size.int64Value)-\(modified.timeIntervalSince1970)"
    }

    /// The settings and the program the system isn't running yet, nil when it is or shouldn't.
    private func updated() async throws(Reason) -> (settings: LocalHostSettings, program: String)? {
        guard let settings = try app.settings.read(), let program else { return nil }
        switch agent.status {
        case .enabled:
            if settings.program == program, await start.isUp() { return nil }
            return (settings, program)
        case .notRegistered, .notFound: return settings.program == nil ? nil : (settings, program)
        default: return nil
        }
    }

    private func isBuilding() -> Bool {
        guard HostRunFile(home: app.home).isHeld else { return false }
        return storedActivity()?.isBuilding ?? false
    }

    private func dropWithoutData() async throws {
        guard try app.settings.read() == nil else { return }
        await HostAgent(host: self).dropEarlierJobs()
        guard [.enabled, .requiresApproval].contains(agent.status) else { return }
        try await agent.unregister()
        Self.log.note("a host without its data unregistered")
    }

    /// An update registers under a new label, which the system would allow again. A host the person
    /// doesn't allow is not one to register then.
    private func forgetProgramIfNotAllowed() throws {
        guard agent.status == .requiresApproval, try app.settings.read()?.program != nil else { return }
        try app.settings.change(from: LocalHostSettings()) { $0.program = nil }
    }

    /// The old host finishes the builds it runs, since registering the new one stops it.
    public func registerUpdatedProgram() async {
        do {
            try await dropWithoutData()
            try forgetProgramIfNotAllowed()
            guard try await updated() != nil else { return }
            await HostActivity.buildsEnd(Self.signals(in: activityFolder), isBuilding: isBuilding)
            guard let (settings, program) = try await updated(), try app.settings.read() == settings else { return }
            try await startAgent()
            try app.settings.change(from: settings) { $0.program = program }
            Self.log.note("the updated app's host registered")
        } catch {
            Self.log.problem("the updated app's host not registered: \(error)")
        }
    }

    func card() -> HostCard? {
        guard let data = try? Data(contentsOf: app.home.appending(path: HostCard.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostCard.self, from: data)
    }

    private func report() -> HostReport? {
        guard let data = try? Data(contentsOf: app.home.appending(path: HostReport.fileName)) else { return nil }
        return try? JSONDecoder().decode(HostReport.self, from: data)
    }
}
#endif
