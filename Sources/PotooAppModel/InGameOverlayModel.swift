import Foundation
import Observation
import PotooInterface
import enum BurrowCore.Scope

/// The overlay over a running game: what the player can do without leaving it.
@Observable
public final class InGameOverlayModel: Identifiable {
    public let session: ActiveSession
    public let gameName: String
    /// The settings the game takes at once, drawn as on its settings page; nil when it takes none.
    public let adjustments: SettingsModel?
    public var failure: Reason?
    /// The room this device hosts for friends, if any.
    public private(set) var hostedRoom: RoomState?
    /// The friends invited from the menu since it opened, so their rows say so.
    public private(set) var invited: Set<PersonID> = []
    /// The pages open over the menu, the last one in front.
    public var path: [Page] = []

    public enum Page: Hashable, Sendable {
        case room(RoomID)
        case adjustments
        case friends
        case chat(Scope)
        case cheats
        case amiibo
        case valueSearch
    }

    private let services: AppServices

    public var id: SessionID { session.id }
    public var offersScreenshot: Bool { session.capabilities.contains(.screenshots) }
    /// The amiibo page, when the game reads amiibo and the engine can show it one.
    public let amiibo: AmiiboModel?
    /// The game's cheats, where cheats exist.
    public let cheats: CheatsModel?
    /// Find a Value, when the running game's engine can search its memory.
    public let valueSearch: ValueSearchModel?

    init(session: ActiveSession, gameName: String, live: Set<SettingID>, search: (any ValueSearch)?, services: AppServices) {
        self.session = session
        self.gameName = gameName
        self.services = services
        adjustments = live.isEmpty ? nil : SettingsModel(title: session.title, live: live, services: services)
        cheats = services.cheats.map { CheatsModel(title: session.title, library: $0, installer: services.installer, sessions: services.sessions) }
        valueSearch = search.map { ValueSearchModel(title: session.title, search: $0, services: services) }
        amiibo = session.capabilities.contains(.amiibo) ? services.amiibo.map { AmiiboModel(title: session.title, library: $0, games: services.library) } : nil
    }

    func takeScreenshot() async -> Bool {
        failure = await attempt { try await self.services.sessions.takeScreenshot() }
        return failure == nil
    }

    func scanAmiibo(_ file: URL) async -> Bool {
        failure = await attempt { try await self.services.sessions.scanAmiibo(file) }
        return failure == nil
    }

    /// Finds the room this device hosts for friends, which the Friends page invites into.
    public func refreshHostedRoom() async {
        if let state = await services.rooms.hosted(), case .friends = state.kind {
            hostedRoom = state
        } else {
            hostedRoom = nil
        }
    }

    /// Whether Invite is offered for this friend: this device hosts a room, they are not in it
    /// and have not been invited from this menu yet.
    public func canInvite(_ person: PersonID) -> Bool {
        guard let hostedRoom, !invited.contains(person) else { return false }
        return !hostedRoom.seats.seats.contains { $0.person == person }
    }

    public func invite(_ person: PersonID) async {
        guard let hostedRoom else { return }
        do throws(Reason) {
            _ = try await services.rooms.invite(person, to: hostedRoom.id)
            invited.insert(person)
        } catch {
            failure = error
        }
    }

    public func quit() async {
        await services.sessions.stop()
    }
}
