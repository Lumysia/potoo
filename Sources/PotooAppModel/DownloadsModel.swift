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

        /// Whether work on this game is going on, as opposed to a preparation that stopped and waits for a retry.
        public var isWorking: Bool {
            if case .failed = preparation { false } else { true }
        }
    }

    public private(set) var tasks: [Task] = []
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public var isActive: Bool {
        tasks.contains(where: \.isWorking)
    }

    public func follow() async {
        let installer = services.installer.changes()
        let library = services.library.changes()
        let client = services.buildClient.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in installer { await self.reload() } }
            group.addTask { for await _ in library { await self.reload() } }
            group.addTask { for await _ in client { await self.reload() } }
        }
    }

    public func reload() async {
        async let items = services.library.items()
        async let states = services.installer.states()
        async let hosts = services.buildClient.hosts()
        let byTitle = Dictionary(await items.map { ($0.entry.title, $0) }, uniquingKeysWith: { first, _ in first })
        let hostNames = Dictionary(await hosts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        tasks = await states.compactMap { state in
            guard let preparation = state.preparation else { return nil }
            let item = byTitle[state.title]
            return Task(title: state.title, name: item?.entry.name ?? state.title.rawValue, hostName: item?.choice.flatMap { hostNames[$0.host] }, preparation: preparation)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
