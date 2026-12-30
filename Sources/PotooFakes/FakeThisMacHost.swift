import Foundation
import PotooInterface

public actor FakeThisMacHost: ThisMacHost {
    public static let defaultOutput = URL(fileURLWithPath: "/Fake/Builds", isDirectory: true)

    public private(set) var current: ThisMacHostState = .off
    public var refusal: Reason?
    public private(set) var archives = false
    public private(set) var restarts = 0
    private var startedAt: Date?
    private var kept = HostFolders(output: FakeThisMacHost.defaultOutput, outputAvailableBytes: 412_000_000_000)
    private var followers: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init() {}

    public func refuse(with reason: Reason?) {
        refusal = reason
    }

    public func find(_ report: GameFolderReport, presence: FolderPresence = .connected) {
        guard let index = kept.games.firstIndex(where: { $0.folder.path == report.path }) else { return }
        kept.games[index].found = report
        kept.games[index].presence = presence
        changed()
    }

    public func state() async -> ThisMacHostState {
        current
    }

    public func turnOn() async throws(Reason) {
        if let refusal { throw refusal }
        current = .on(card: HostCard(person: "fake-host", friendCode: "FAKE-HOST-CODE-0001", name: "Fake build host"))
        startedAt = Date()
        keeps = keeps ?? HostContents(engines: 3_200_000_000, settings: 4_000_000, builds: 48_000_000_000)
        changed()
    }

    public func turnOff() async throws(Reason) {
        current = .off
        startedAt = nil
        changed()
    }

    public private(set) var keeps: HostContents?
    public private(set) var removals: [Bool] = []

    public func keep(_ contents: HostContents?) {
        keeps = contents
        changed()
    }

    public func isSetUp() async -> Bool {
        keeps != nil
    }

    public func contents() async -> HostContents {
        keeps ?? HostContents()
    }

    public func remove(builds: Bool) async throws(Reason) {
        if let refusal { throw refusal }
        removals.append(builds)
        current = .off
        startedAt = nil
        keeps = nil
        kept.games = []
        asking = []
        changed()
    }

    public func restart() async throws(Reason) {
        guard case .on = current else { return }
        restarts += 1
        startedAt = Date()
        changed()
    }

    public func started() async -> Date? {
        startedAt
    }

    public func folders() async -> HostFolders {
        kept
    }

    public func addGameFolders(_ folders: [URL]) async throws(Reason) {
        let paths = folders.reduce(kept.games.map(\.folder.path)) { GameFolderList.adding($1.path, to: $0) }
        kept.games = paths.map { path in
            kept.games.first { $0.folder.path == path } ?? HostGameFolder(folder: URL(fileURLWithPath: path, isDirectory: true), presence: .connected)
        }
        changed()
    }

    public func removeGameFolder(_ folder: URL) async throws(Reason) {
        let paths = GameFolderList.removing(folder.path, from: kept.games.map(\.folder.path))
        kept.games.removeAll { !paths.contains($0.folder.path) }
        changed()
    }

    public func setOutput(_ folder: URL?) async throws(Reason) {
        kept.output = folder ?? Self.defaultOutput
        kept.outputIsDefault = folder == nil
        changed()
    }

    private var asking: [HostPerson] = []

    public func ask(_ person: HostPerson) {
        asking.append(person)
        changed()
    }

    public func people() async -> [HostPerson] {
        if case .on = current { asking } else { [] }
    }

    private var trouble: Reason?

    public func report(problem: Reason?) {
        trouble = problem
        changed()
    }

    public func problem() async -> Reason? {
        if case .on = current { trouble } else { nil }
    }

    private var shown = HostActivity()

    public func report(_ activity: HostActivity) {
        shown = activity
        changed()
    }

    public func order(_ order: HostOrder) async throws(Reason) {
        switch order {
        case .answer(let person, let allow):
            guard let index = asking.firstIndex(where: { $0.id == person }) else { return }
            if allow { asking[index].isAllowed = true } else { asking.remove(at: index) }
        case .cancel(let job):
            guard let index = shown.jobs.firstIndex(where: { $0.id == job && $0.state.isOpen }) else { return }
            shown.jobs[index].state = .cancelled
        case .buildAgain(let job):
            guard var again = shown.jobs.first(where: { $0.id == job && !$0.state.isOpen }) else { return }
            again.id = UUID().uuidString
            again.state = .queued
            again.askedBy = []
            shown.jobs.insert(again, at: 0)
        case .build(let title, let platform):
            shown.jobs.insert(HostJob(id: UUID().uuidString, kind: .game, state: .queued, title: title, name: title.rawValue, platform: platform, engine: BuildEngine(engine: shown.engines.first?.id ?? "fake", commit: shown.engines.first?.current ?? ""), created: Date()), at: 0)
        case .delete(let build):
            shown.builds.removeAll { $0.id == build }
            shown.storedBytes = shown.builds.map(\.bytes).reduce(0, +)
        case .checkEngines:
            check = EngineCheck(last: Date())
        }
        changed()
    }

    public func activity() async -> HostActivity {
        if case .on = current { shown } else { HostActivity() }
    }

    public func activityChanges() async -> AsyncStream<Void> {
        await changes()
    }

    public func changes() async -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        followers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.forget(id) } }
        return stream
    }

    private var known: [HostEngine] = []
    private var settings: [EngineID: EngineSwitch] = [:]

    public func report(_ engines: [HostEngine]) {
        known = engines
        changed()
    }

    public func engines() async -> [HostEngine] {
        known
    }

    public func setting(for engine: EngineID) async -> EngineSwitch {
        settings[engine] ?? .newest
    }

    public func set(_ engine: EngineID, to setting: EngineSwitch) async throws(Reason) {
        if let refusal { throw refusal }
        settings[engine] = setting
        guard let index = known.firstIndex(where: { $0.id == engine }) else { return }
        known[index].current = switch setting {
        case .off: nil
        case .newest: known[index].versions.last?.commit
        case .version(let commit): commit
        }
        changed()
    }

    private var frequency = UpdateFrequency.daily
    private var check = EngineCheck()

    public func report(_ check: EngineCheck) {
        self.check = check
        changed()
    }

    public func engineUpdates() async -> UpdateFrequency {
        frequency
    }

    public func setEngineUpdates(_ frequency: UpdateFrequency) async throws(Reason) {
        if let refusal { throw refusal }
        self.frequency = frequency
        changed()
    }

    public func engineCheck() async -> EngineCheck {
        check
    }

    public func makesPipelineArchives() async -> Bool {
        archives
    }

    public func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        archives = on
    }

    private func forget(_ id: UUID) {
        followers[id] = nil
    }

    private func changed() {
        followers.values.forEach { $0.yield() }
    }
}
