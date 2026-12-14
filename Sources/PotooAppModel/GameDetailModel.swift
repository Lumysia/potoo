import Foundation
import Observation
import PotooInterface

@Observable
public final class GameDetailModel {
    public struct Source: Hashable, Sendable {
        public var hostName: String
        public var isHostOnline: Bool
        public var version: HostGame.Version?
        public var addOns: [String]
    }

    public let title: TitleID
    public private(set) var game: Game?
    public private(set) var source: Source?
    public private(set) var playTime = Duration.zero
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public var canCancel: Bool {
        switch game?.install.preparation {
        case .building, .downloadable, .downloading: true
        case .placing, .failed, nil: false
        }
    }

    public var canInstall: Bool {
        guard let game, !game.isInstalled else { return false }
        return game.install.preparation == nil
    }

    public var canRetry: Bool {
        if case .failed = game?.install.preparation { true } else { false }
    }

    public var canRollBack: Bool {
        game?.install.fallback != nil && game?.install.awaitingFirstLaunch == true
    }

    public func follow() async {
        let library = services.library.changes()
        let installer = services.installer.changes()
        let sessions = services.sessions.changes()
        let client = services.buildClient.changes()
        let covers = services.covers.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask {
                for await change in library {
                    if change == .items || change == .choice(self.title) { await self.reload() }
                }
            }
            group.addTask {
                for await title in installer where title == self.title { await self.reload() }
            }
            group.addTask {
                for await change in sessions {
                    if case .ended(let record) = change, record.title == self.title { await self.reload() }
                }
            }
            group.addTask { for await _ in client { await self.reload() } }
            group.addTask { for await _ in covers { await self.reload() } }
        }
    }

    public func reload() async {
        guard let item = await services.library.item(title), !item.entry.removed else {
            game = nil
            isLoaded = true
            return
        }
        async let install = services.installer.state(of: title)
        async let records = services.sessions.records(of: title)
        async let playTime = services.sessions.playTime(of: title)
        game = Game(item: item, install: await install, records: await records, cover: await services.covers.cover(of: item))
        self.playTime = await playTime
        source = await source(of: item)
        isLoaded = true
    }

    public func install() async {
        failure = await attempt { try await self.services.installer.prepare(self.title, on: nil) }
    }

    public func cancel() async {
        await services.installer.cancel(title)
    }

    public func rollBack() async {
        failure = await attempt { try await self.services.installer.rollBack(self.title) }
    }

    private func source(of item: LibraryItem) async -> Source? {
        guard let choice = item.choice else { return nil }
        let host = await services.buildClient.hosts().first { $0.id == choice.host }
        let game = await services.buildClient.catalog(of: choice.host)?.games.first { $0.title == title }
        return Source(
            hostName: host?.name ?? choice.host.rawValue,
            isHostOnline: host?.status != nil,
            version: game?.versions.first { $0.update == choice.update },
            addOns: game?.dlc.filter { choice.dlc.contains($0.digest) }.map(\.name) ?? []
        )
    }
}
