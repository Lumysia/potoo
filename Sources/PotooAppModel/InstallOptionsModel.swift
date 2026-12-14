import Foundation
import Observation
import PotooInterface

@Observable
public final class InstallOptionsModel {
    public let title: TitleID
    public private(set) var install: InstallState?
    public private(set) var chosen: InstallPlan?
    public var plan: InstallPlan?
    public private(set) var isVerifying = false
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public var hasChanges: Bool { plan != nil && plan != chosen }

    /// A new version waits for its first start and the one before it is still kept.
    public var canRollBack: Bool {
        install?.fallback != nil && install?.awaitingFirstLaunch == true
    }

    public func load() async {
        guard let item = await services.library.item(title) else { return }
        install = await services.installer.state(of: title)
        guard let choice = item.choice, let hostGame = await services.buildClient.catalog(of: choice.host)?.games.first(where: { $0.title == title }) else {
            chosen = nil
            plan = nil
            return
        }
        chosen = InstallPlan(game: hostGame, current: choice)
        plan = chosen
    }

    public func apply() async {
        guard let plan, hasChanges else { return }
        failure = await attempt { try await self.services.library.choose(plan.choice()) }
        if failure == nil { chosen = plan }
    }

    public func rollBack() async {
        failure = await attempt { try await self.services.installer.rollBack(self.title) }
        install = await services.installer.state(of: title)
    }

    public func verify() async {
        isVerifying = true
        defer { isVerifying = false }
        failure = await attempt { try await self.services.installer.verify(self.title) }
    }

    public func remove() async -> Bool {
        failure = await attempt { try await self.services.installer.delete(self.title) }
        install = await services.installer.state(of: title)
        return failure == nil
    }
}
