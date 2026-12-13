import Foundation
import Observation
import PotooInterface

@Observable
public final class PlayModel {
    public struct Panel: Identifiable, Hashable, Sendable {
        public var id: TitleID { title }
        public var title: TitleID
        public var name: String
        public var options: PlayOptions
    }

    public private(set) var panel: Panel?
    public private(set) var launching: TitleID?
    public var failure: Reason?
    public let prompts = LaunchPrompts()

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    public func action(for title: TitleID) async -> PlayAction {
        await services.sessions.play(title)
    }

    public func play(_ title: TitleID) async {
        switch await action(for: title) {
        case .unavailable(let reason):
            failure = reason
        case .start(let request):
            await start(request)
        case .choose(let options):
            let name = await services.library.item(title)?.entry.name ?? title.rawValue
            panel = Panel(title: title, name: name, options: options)
        }
    }

    public func playOffline() async {
        guard let panel else { return }
        self.panel = nil
        await start(panel.options.offline)
    }

    public func join(link: URL) async -> Reason? {
        let pass: RoomPass
        do throws(Reason) {
            pass = try RoomPass(link: link)
        } catch {
            return error
        }
        return await join(pass)
    }

    public func join(_ pass: RoomPass) async -> Reason? {
        if case .unavailable(let reason) = await services.rooms.availability(of: pass) { return reason }
        panel = nil
        await start(LaunchRequest(title: pass.title, room: .pass(pass)))
        return nil
    }

    public func closePanel() {
        panel = nil
    }

    public func start(_ request: LaunchRequest) async {
        guard launching == nil else { return }
        launching = request.title
        defer {
            launching = nil
            prompts.dismiss()
        }
        failure = await attempt { _ = try await self.services.sessions.start(request, decisions: self.prompts) }
    }
}
