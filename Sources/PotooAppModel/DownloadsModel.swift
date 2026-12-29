import Foundation
import Observation
import PotooInterface

@Observable
public final class DownloadsModel {
    public struct Task: Identifiable, Hashable, Sendable {
        public var id: TitleID { title }
        public var title: TitleID
        public var name: String
        public var hostName: String?
        public var preparation: InstallState.Preparation
        public var expectedDownload: Int64? = nil

        public var isWorking: Bool { preparation.isWorking }
    }

    private var stored: [Task] = []
    private var latest: [TitleID: InstallState.Preparation] = [:]
    private var combined = CombinedProgress()
    @ObservationIgnored private var installed: [TitleID: BuildRequestID?] = [:]
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public var tasks: [Task] {
        stored.map { task in
            var task = task
            task.preparation = current(task.preparation, of: task.title)
            return task
        }
    }

    public func current(_ known: InstallState.Preparation, of title: TitleID) -> InstallState.Preparation {
        guard let latest = latest[title], latest.isSameStep(as: known) else { return known }
        return latest
    }

    public var isActive: Bool {
        tasks.contains(where: \.isWorking)
    }

    public var isMoving: Bool {
        tasks.contains(where: \.preparation.isMoving)
    }

    /// How far everything under way is together; nil while there is nothing to tell it from.
    public var fraction: Double? { combined.fraction }

    public func follow() async {
        let installer = services.installer.changes()
        let progress = services.installer.progress()
        let library = services.library.changes()
        let client = services.buildClient.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in installer { await self.reload() } }
            group.addTask { for await _ in library { await self.reload() } }
            group.addTask { for await change in client where change == .hosts { await self.reload() } }
            group.addTask { for await report in progress { await self.take(report) } }
        }
    }

    private func take(_ report: InstallProgress) {
        latest[report.title] = report.preparation
        combined.follow(tasks, at: .now)
    }

    public func reload() async {
        let read = await outcome { () async throws(Reason) in try await self.services.library.items() }
        let items = (try? read.get()) ?? []
        async let states = services.installer.states()
        async let hosts = services.buildClient.hosts()
        let byTitle = Dictionary(items.map { ($0.entry.title, $0) }, uniquingKeysWith: { first, _ in first })
        let hostNames = Dictionary(await hosts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let known = await states
        var finished: Set<TitleID> = []
        for state in known {
            let isWorking = state.preparation?.isWorking == true, build = state.current?.request
            if !isWorking, let build, let before = installed[state.title], before != build { finished.insert(state.title) }
            if !isWorking || !installed.keys.contains(state.title) { installed.updateValue(build, forKey: state.title) }
        }
        stored = known.compactMap { state in
            guard let preparation = state.preparation else { return nil }
            let item = byTitle[state.title]
            return Task(title: state.title, name: item?.entry.name.resolved() ?? state.title.rawValue, hostName: item?.choice.flatMap { hostNames[$0.host] }, preparation: preparation, expectedDownload: state.expectedDownload)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        combined.follow(tasks, finished: finished, at: .now)
        isLoaded = true
    }

    public func cancel(_ task: Task) async {
        await services.installer.cancel(task.title)
    }

    public func allowRelay(_ task: Task) async {
        await services.installer.allowRelay(task.title)
    }

    public func retry(_ task: Task) async {
        failure = await attempt { try await self.services.installer.prepare(task.title, on: nil) }
    }
}
