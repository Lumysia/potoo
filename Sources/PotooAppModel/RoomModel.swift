import Foundation
import Observation
import PotooInterface

@Observable
public final class RoomModel {
    public let id: RoomID
    public private(set) var state: RoomState?
    public private(set) var diagnostics: RoomDiagnostics?
    public private(set) var link: URL?
    /// The seats, the room's one-line state and whether it can start, for the page.
    public private(set) var lobby: RoomLobby?
    /// Friends invited from this page while it is open.
    public private(set) var invited: Set<PersonID> = []
    public var failure: Reason?

    private let services: AppServices

    public init(id: RoomID, services: AppServices) {
        self.id = id
        self.services = services
    }

    public static let capacities = 2...8

    public var access: RoomAccess? {
        if case .friends(let access) = state?.kind { access } else { nil }
    }

    public var isPublic: Bool { state?.kind == .public }

    public func follow() async {
        let rooms = services.rooms.changes()
        let sessions = services.sessions.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask {
                for await change in rooms {
                    switch change {
                    case .state(self.id), .diagnostics(self.id), .closed(self.id): await self.reload()
                    default: break
                    }
                }
            }
            group.addTask {
                for await change in sessions {
                    switch change {
                    case .started, .ended: await self.reload()
                    case .playable, .overlayRequested: break
                    }
                }
            }
        }
    }

    /// A room the page showed and the module has since dropped is closed, never loading again.
    public func reload() async {
        if let current = await services.rooms.state(of: id) {
            state = current
        } else if var gone = state {
            gone.isClosed = true
            state = gone
        }
        diagnostics = await services.rooms.diagnostics(of: id)
        link = try? state?.pass?.link()
        let session = await services.sessions.current()
        lobby = state.map { RoomLobby(state: $0, diagnostics: diagnostics, session: session) }
    }

    /// Whether Invite is offered for this friend: the host of a friend room offers it to those
    /// not in the room and not yet invited from this page.
    public func canInvite(_ person: PersonID) -> Bool {
        guard let state, state.isHost, case .friends = state.kind, !invited.contains(person) else { return false }
        return !state.seats.seats.contains { $0.person == person }
    }

    public func invite(_ person: PersonID) async {
        do throws(Reason) {
            _ = try await services.rooms.invite(.person(person), to: id)
            invited.insert(person)
        } catch {
            failure = error
        }
    }

    public func setAccess(_ access: RoomAccess) async {
        failure = await attempt { try await self.services.rooms.setAccess(access, of: self.id) }
        await reload()
    }

    public func setCapacity(_ capacity: Int) async {
        failure = await attempt { try await self.services.rooms.setCapacity(capacity, of: self.id) }
        await reload()
    }

    public func renewLink() async {
        failure = await attempt { _ = try await self.services.rooms.renewTicket(of: self.id) }
        await reload()
    }

    public func approve(_ request: JoinRequest) async {
        failure = await attempt { try await self.services.rooms.approve(request, in: self.id) }
        await reload()
    }

    public func deny(_ request: JoinRequest) async {
        failure = await attempt { try await self.services.rooms.deny(request, in: self.id) }
        await reload()
    }

    public func remove(_ seat: Seat) async {
        failure = await attempt { try await self.services.rooms.remove(seat: seat.number, from: self.id) }
        await reload()
    }

    public func block(_ seat: Seat) async {
        failure = await attempt { try await self.services.rooms.block(seat: seat.number, in: self.id) }
        await reload()
    }

    public func leave() async {
        if state?.isHost == true {
            await services.rooms.close(id)
        } else {
            await services.rooms.leave(id)
        }
        await reload()
    }

    public func silentPairs() -> [(from: Int, to: Int)] {
        guard let state, let diagnostics else { return [] }
        return diagnostics.silentPairs(among: state.seats.seats.map(\.number))
    }
}
