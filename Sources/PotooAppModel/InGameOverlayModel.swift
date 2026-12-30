import BurrowCore
import Foundation
import Observation
import PotooInterface

@Observable
public final class InGameOverlayModel: Identifiable {
    public let session: ActiveSession
    public let gameName: String
    public let adjustments: SettingsModel?
    public var failure: Reason?
    public private(set) var hostedRoom: RoomState?
    public private(set) var invited: Set<InviteChat> = []
    public var path: [Page] = []

    public enum Page: Hashable, Sendable {
        case room(RoomRef)
        case adjustments
        case friends
        case call
        case chat(Scope)
        case cheats
        case amiibo
        case valueSearch
    }

    private let services: AppServices

    public var id: SessionID { session.id }
    public var offersScreenshot: Bool { session.capabilities.contains(.screenshots) }
    public let amiibo: AmiiboModel?
    public let cheats: CheatsModel?
    public let valueSearch: ValueSearchModel?

    init(session: ActiveSession, gameName: String, live: Set<SettingID>, search: (any ValueSearch)?, services: AppServices, scanAmiibo: @escaping AmiiboReader) {
        self.session = session
        self.gameName = gameName
        self.services = services
        adjustments = live.isEmpty ? nil : SettingsModel(title: session.title, live: live, services: services)
        cheats = session.capabilities.contains(.cheats) ? services.cheats.map { CheatsModel(title: session.title, library: $0, services: services) } : nil
        valueSearch = search.map { ValueSearchModel(title: session.title, search: $0, services: services) }
        amiibo = session.capabilities.contains(.amiibo) ? services.amiibo.map { AmiiboModel(title: session.title, library: $0, games: services.library, reader: scanAmiibo) } : nil
    }

    func takeScreenshot() async -> Bool {
        failure = await attempt { try await self.services.sessions.takeScreenshot() }
        return failure == nil
    }

    public func refreshHostedRoom() async {
        if let state = await services.rooms.hosted(), case .friends = state.kind {
            hostedRoom = state
        } else {
            hostedRoom = nil
        }
    }

    public func canInvite(_ chat: InviteChat) -> Bool {
        guard let hostedRoom, !invited.contains(chat) else { return false }
        return !hostedRoom.seats.seats.contains { .person($0.person) == chat }
    }

    public func invite(_ chat: InviteChat) async {
        guard let hostedRoom else { return }
        do throws(Reason) {
            _ = try await services.rooms.invite(chat, to: hostedRoom.id)
            invited.insert(chat)
        } catch {
            failure = error
        }
    }

    public func quit() async {
        await services.sessions.stop()
    }
}
