import Foundation
import Observation
import PotooInterface

@Observable
public final class ThisMacHostModel {
    public private(set) var state: ThisMacHostState = .off
    public private(set) var folders: HostFolders?
    public private(set) var people: [HostPerson] = []
    public private(set) var problem: Reason?
    public private(set) var engines: [Engine] = []
    public private(set) var engineUpdates = UpdateFrequency.daily
    public private(set) var engineCheck = EngineCheck()
    public private(set) var makesPipelineArchives = false
    public private(set) var started: Date?
    public private(set) var unfinished: [HostJob] = []
    public private(set) var isPaused = false
    public private(set) var isSetUp = false
    public private(set) var contents: HostContents?
    public var failure: Reason?
    private let host: any ThisMacHost

    public struct Engine: Identifiable, Hashable, Sendable {
        public var engine: HostEngine
        public var setting: EngineSwitch
        public var id: EngineID { engine.id }

        public var chosen: EngineVersion? {
            if case .version(let commit) = setting, let version = engine.versions.first(where: { $0.commit == commit }) { return version }
            return setting == .off ? nil : engine.versions.last
        }

        public var current: EngineVersion? { engine.versions.first { $0.commit == engine.current } }
        public var options: [EngineOption<EngineSwitch>] {
            engine.versions.options(following: engine.versions.last?.commit, tagged: .newest, as: .newest) { .version(commit: $0) }
        }

        public var selection: EngineSwitch {
            setting == .off || options.contains { $0.choice == setting } ? setting : .newest
        }

        public var isBehind: Bool { chosen != nil && current != chosen }
    }

    public init(host: any ThisMacHost) {
        self.host = host
    }

    public var isOn: Bool {
        if case .off = state { false } else { true }
    }

    public var building: HostJob? {
        unfinished.first { $0.state == .running }
    }

    public var waiting: Int {
        unfinished.count(where: { $0.state == .queued })
    }

    public func reload() async {
        state = await host.state()
        folders = await host.folders()
        people = await host.people()
        problem = await host.problem()
        var engines: [Engine] = []
        for engine in await host.engines() { engines.append(Engine(engine: engine, setting: await host.setting(for: engine.id))) }
        self.engines = engines
        engineUpdates = await host.engineUpdates()
        engineCheck = await host.engineCheck()
        makesPipelineArchives = await host.makesPipelineArchives()
        started = await host.started()
        isSetUp = await host.isSetUp()
        await reloadActivity()
    }

    private func reloadActivity() async {
        let activity = await host.activity()
        unfinished = activity.jobs.filter(\.state.isOpen)
        isPaused = !unfinished.isEmpty && activity.paused != nil
    }

    public func follow() async {
        let changes = await host.changes()
        let activity = await host.activityChanges()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in changes { await self.reload() } }
            group.addTask { for await _ in activity { await self.reloadActivity() } }
        }
    }

    public func setMakesPipelineArchives(_ on: Bool) async {
        failure = await attempt { try await self.host.setMakesPipelineArchives(on) }
        await reload()
    }

    public func set(_ engine: EngineID, to setting: EngineSwitch) async {
        failure = await attempt { try await self.host.set(engine, to: setting) }
        await reload()
    }

    public func setEngineUpdates(_ frequency: UpdateFrequency) async {
        failure = await attempt { try await self.host.setEngineUpdates(frequency) }
        await reload()
    }

    public func checkEngines() async {
        failure = await attempt { try await self.host.order(.checkEngines) }
        await reload()
    }

    public func turnOn() async {
        failure = await attempt { try await self.host.turnOn() }
        await reload()
    }

    public func turnOff() async {
        failure = await attempt { try await self.host.turnOff() }
        await reload()
    }

    public func measure() async {
        contents = nil
        contents = await host.contents()
    }

    @discardableResult
    public func remove(builds: Bool) async -> Bool {
        failure = await attempt { try await self.host.remove(builds: builds) }
        await reload()
        return failure == nil
    }

    public func restart() async {
        failure = await attempt { try await self.host.restart() }
        await reload()
    }

    public func addGameFolders(_ folders: [URL]) async {
        failure = await attempt { try await self.host.addGameFolders(folders) }
        await reload()
    }

    public func removeGameFolder(_ folder: URL) async {
        failure = await attempt { try await self.host.removeGameFolder(folder) }
        await reload()
    }

    public func answer(_ person: HostPerson, allow: Bool) async {
        failure = await attempt { try await self.host.order(.answer(person: person.id, allow: allow)) }
        await reload()
    }

    public func setOutput(_ folder: URL?) async {
        failure = await attempt { try await self.host.setOutput(folder) }
        await reload()
    }
}

@Observable
public final class BuildHostActivityModel {
    public private(set) var isOn = false
    public private(set) var jobs: [HostJob] = []
    public private(set) var builds: [StoredBuild] = []
    public private(set) var storedBytes: Int64 = 0
    public private(set) var engines: [EngineOffer] = []
    public private(set) var paused: Reason?
    public private(set) var availableBytes: Int64?
    public var failure: Reason?
    private let host: any ThisMacHost

    public init(host: any ThisMacHost) {
        self.host = host
    }

    public var open: [HostJob] { jobs.filter(\.state.isOpen) }
    public var recent: [HostJob] { jobs.filter { !$0.state.isOpen } }

    public func isOffered(_ build: StoredBuild) -> Bool {
        engines.contains { $0.id == build.engine.engine && $0.offers(build.engine.commit) }
    }

    public func reload() async {
        if case .off = await host.state() { isOn = false } else { isOn = true }
        let activity = await host.activity()
        jobs = activity.jobs
        builds = activity.builds
        storedBytes = activity.storedBytes
        engines = activity.engines
        paused = open.isEmpty ? nil : activity.paused
        availableBytes = await host.folders().outputAvailableBytes
    }

    public func follow() async {
        let changes = await host.activityChanges()
        await reload()
        for await _ in changes {
            await reload()
        }
    }

    public func cancel(_ job: HostJob) async {
        await send(.cancel(job: job.id))
    }

    public func buildAgain(_ job: HostJob) async {
        await send(.buildAgain(job: job.id))
    }

    public func delete(_ build: StoredBuild) async {
        await send(.delete(build: build.id))
    }

    private func send(_ order: HostOrder) async {
        failure = await attempt { try await self.host.order(order) }
        await reload()
    }
}
