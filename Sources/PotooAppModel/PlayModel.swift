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
        public var opening = Opening.choices

        /// The page the panel shows first.
        public enum Opening: Hashable, Sendable {
            case choices
            case together
            /// The room this device hosts, reached from outside the panel.
            case room(RoomID)
        }
    }

    public private(set) var panel: Panel? {
        didSet {
            if panel?.title != oldValue?.title || panel?.options.together.isAvailable != true {
                friendRooms = []
            }
            if panel == nil { invitee = nil }
        }
    }
    /// The chat the panel's next new room invites as soon as it is open.
    public private(set) var invitee: InviteChat?
    public private(set) var launching: TitleID?
    public private(set) var friendRooms: [FriendRoomEntry] = []
    /// The room this device hosts now. It stays open until its host closes it, so every place
    /// that offers a new room shows this one instead.
    public private(set) var hostedRoom: RoomState?
    /// The rooms this device tried to join and couldn't, with why, so their invitations stop
    /// offering what isn't there. A join that works takes its room off again.
    public private(set) var missedRooms: [RoomID: Reason] = [:]
    /// The hosted room that kept a new one from opening, until the player has answered. The
    /// answer names the room itself, since a dialog clears this as it closes.
    public var roomInTheWay: RoomState?
    /// The overlay over the running game, while the player has it open.
    public private(set) var overlay: InGameOverlayModel?
    /// The game this device runs and the room it is in, or the room it hosts while none runs.
    public private(set) var now: NowPlaying?
    public var failure: Reason?
    public let prompts: LaunchPrompts
    private var launchTask: Task<Reason?, Never>?
    private var openingOverlay = false

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
        prompts = LaunchPrompts { peer in
            guard case .ready(let burrow) = services.burrow, let device = burrow.identity.devices.all.first(where: { $0.id.description == peer }) else { return .unknown }
            return device.isThisDevice ? .thisDevice : .device(device.name)
        }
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
            let name = await services.library.item(title)?.entry.name.resolved() ?? title.rawValue
            panel = Panel(title: title, name: name, options: options)
        }
    }

    /// Opens the Play panel on Play Together; a game that can't play with others just starts.
    /// With a chat, the room the panel opens next invites it.
    public func playTogether(_ title: TitleID, inviting chat: InviteChat? = nil) async {
        guard case .choose(let options) = await action(for: title) else {
            await play(title)
            return
        }
        let name = await services.library.item(title)?.entry.name.resolved() ?? title.rawValue
        panel = Panel(title: title, name: name, options: options, opening: .together)
        invitee = chat
    }

    /// The games of the list that open the Play panel, so that a room can be opened for them,
    /// in the list's order.
    public func playableTogether(_ games: [Game]) async -> [Game] {
        var playable: [Game] = []
        for game in games {
            if case .choose = await action(for: game.id) { playable.append(game) }
        }
        return playable
    }

    /// The friend room this device hosts, which an invitation from a chat goes to.
    public var hostedFriendRoom: RoomState? {
        guard let hostedRoom, case .friends = hostedRoom.kind else { return nil }
        return hostedRoom
    }

    /// Invites a chat to the friend room this device hosts; false when it hosts none, so the
    /// player picks a game instead.
    public func inviteToHostedRoom(_ chat: InviteChat) async -> Bool {
        await refreshHostedRoom()
        guard let room = hostedFriendRoom else { return false }
        do throws(Reason) {
            _ = try await services.rooms.invite(chat, to: room.id)
        } catch {
            failure = error
        }
        return true
    }

    public func playOffline() async {
        guard let panel else { return }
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

    /// Joins a friend's room. The pass of the room this device hosts (the player's own invitation
    /// or link) shows that room instead, since nobody joins the room they host.
    public func join(_ pass: RoomPass) async -> Reason? {
        await refreshHostedRoom()
        if let hostedRoom, pass.room == hostedRoom.id {
            await showRoom(hostedRoom.id)
            return nil
        }
        if case .unavailable(let reason) = await services.rooms.availability(of: pass) {
            missedRooms[pass.room] = Self.endsInvitation(reason) ? reason : nil
            return reason
        }
        let reason = await launch(LaunchRequest(title: pass.title, room: .pass(pass)))
        missedRooms[pass.room] = reason.flatMap { Self.endsInvitation($0) ? $0 : nil }
        return reason
    }

    /// Whether a failed join says something about the room itself, not about this device or
    /// the game: a room that closed or can't be reached, an invitation that ran out.
    private static func endsInvitation(_ reason: Reason) -> Bool {
        [Reason.roomClosed.code, Reason.roomUnreachable.code, Reason.inviteExpired.code].contains(reason.code)
    }

    public func openRoom(access: RoomAccess, capacity: Int) async -> RoomID? {
        await opened { () async throws(Reason) in try await self.services.rooms.open(try await self.spec(capacity: capacity, access: access), as: try await self.hostSeat()) }
    }

    public func openPublicRoom(capacity: Int) async -> RoomID? {
        await opened { () async throws(Reason) in try await self.services.rooms.openPublic(try await self.spec(capacity: capacity), as: try await self.hostSeat(), consented: true) }
    }

    private func opened(_ open: () async throws(Reason) -> RoomState) async -> RoomID? {
        do throws(Reason) {
            let room = try await open()
            hostedRoom = room
            if let invitee {
                self.invitee = nil
                if case .friends = room.kind {
                    do throws(Reason) {
                        _ = try await services.rooms.invite(invitee, to: room.id)
                    } catch {
                        failure = error
                    }
                }
            }
            return room.id
        } catch {
            await refreshHostedRoom()
            if error.code == Reason.hostingRoom.code, let hostedRoom {
                roomInTheWay = hostedRoom
            } else {
                failure = error
            }
            return nil
        }
    }

    /// Brings `hostedRoom` up to date for a place outside the Play panel that shows it.
    public func refreshHostedRoom() async {
        hostedRoom = await services.rooms.hosted()
    }

    /// Opens the Play panel on a room this device is in, hosted or joined.
    public func showRoom(_ id: RoomID) async {
        guard let room = await services.rooms.state(of: id), !room.isClosed else {
            failure = .roomClosed
            return
        }
        switch await action(for: room.spec.title) {
        case .choose(let options): panel = Panel(title: room.spec.title, name: room.spec.gameName, options: options, opening: .room(room.id))
        case .unavailable(let reason): failure = reason
        case .start: break
        }
    }

    /// Puts the running game in front of the app again.
    public func bringForward() async {
        do throws(Reason) {
            try await services.sessions.bringForward()
        } catch {
            failure = error
        }
    }

    public func quit() async {
        await services.sessions.stop()
    }

    /// Keeps `now` to the session and rooms of this device, from their changes.
    public func followNow() async {
        let sessions = services.sessions.changes()
        let rooms = services.rooms.changes()
        await reloadNow()
        await withTaskGroup { group in
            group.addTask {
                for await change in sessions {
                    if case .overlayRequested = change { continue }
                    await self.reloadNow()
                }
            }
            group.addTask {
                for await change in rooms {
                    switch change {
                    case .state, .closed: await self.reloadNow()
                    case .diagnostics, .publicRooms, .friendRooms: break
                    }
                }
            }
        }
    }

    private func reloadNow() async {
        let session = await services.sessions.current()
        let room = if let id = session?.room { await services.rooms.state(of: id) } else { await services.rooms.hosted() }
        now = NowPlaying.make(session: session, room: room)
    }

    /// Closes the hosted room that was in the way, so the player can create the one they wanted.
    public func closeHostedRoom(_ room: RoomID) async {
        roomInTheWay = nil
        await services.rooms.close(room)
        await refreshHostedRoom()
    }

    public func followPanel() async {
        let changes = services.rooms.changes()
        await reloadPanel()
        for await change in changes {
            switch change {
            case .friendRooms: await reloadPanel()
            case .state, .closed: await refreshHostedRoom()
            case .diagnostics, .publicRooms: break
            }
        }
    }

    private func reloadPanel() async {
        await refreshHostedRoom()
        guard let panel, panel.options.together.isAvailable else { return }
        let entries = await services.friendRoomEntries(for: panel.title)
        guard !Task.isCancelled, self.panel == panel else { return }
        friendRooms = entries
    }

    public func publicRooms() async -> [PublicRoomListing] {
        guard let panel, let spec = try? await spec(capacity: 0) else { return [] }
        return await services.rooms.publicRooms(title: panel.title, gameBuild: spec.compatibility.gameBuild)
    }

    public func hide(_ listing: PublicRoomListing) async {
        await services.rooms.hide(listing)
    }

    public func join(_ listing: PublicRoomListing) async {
        await start(LaunchRequest(title: listing.details.title, room: .publicRoom(listing, consented: true)))
    }

    private func spec(capacity: Int, access: RoomAccess = .allFriends) async throws(Reason) -> RoomSpec {
        guard let panel else { throw .notFound }
        let compatibility = try await services.roomCompatibility(of: panel.title)
        return RoomSpec(title: panel.title, gameName: panel.name, compatibility: compatibility, services: panel.options.services, capacity: capacity, access: access)
    }

    private func hostSeat() async throws(Reason) -> SeatRequest {
        guard let panel else { throw .notFound }
        return try await services.sessions.hostSeat(for: panel.title)
    }

    public func startHosting(_ room: RoomID) async {
        guard let title = await services.rooms.state(of: room)?.spec.title else {
            failure = .roomClosed
            return
        }
        await start(LaunchRequest(title: title, room: .hosting(room)))
    }

    public func room(_ id: RoomID) -> RoomModel {
        RoomModel(id: id, services: services)
    }

    public func followOverlay() async {
        for await change in services.sessions.changes() {
            switch change {
            case .overlayRequested(let session):
                await openOverlay(over: session)
            case .ended(let record) where record.session == overlay?.id:
                overlay = nil
            default:
                break
            }
        }
    }

    /// Opens the overlay over the game that is running, as the game's own menu button does.
    public func openOverlay() async {
        guard let session = await services.sessions.current() else { return }
        await openOverlay(over: session.id)
    }

    private func openOverlay(over id: SessionID) async {
        guard overlay == nil, !openingOverlay else { return }
        openingOverlay = true
        defer { openingOverlay = false }
        guard let session = await services.sessions.current(), session.id == id else { return }
        let name = await services.library.item(session.title)?.entry.name.resolved() ?? session.title.rawValue
        let opened = InGameOverlayModel(session: session, gameName: name, live: await services.sessions.liveSettings(), search: await services.sessions.valueSearch(), services: services) { [weak self] file async throws(Reason) in
            try await self?.scanAmiibo(file)
        }
        await services.sessions.showOverlay(true)
        overlay = opened
    }

    public func closeOverlay() async {
        guard overlay != nil else { return }
        overlay = nil
        await services.sessions.showOverlay(false)
    }

    /// Holds an amiibo to the game's reader and goes back to the game, which reads it once it runs.
    private func scanAmiibo(_ file: URL) async throws(Reason) {
        try await services.sessions.scanAmiibo(file)
        await closeOverlay()
    }

    /// Takes a picture of the game as it goes on, so the overlay closes first.
    public func takeScreenshot() async {
        guard let overlay, await overlay.takeScreenshot() else { return }
        await closeOverlay()
    }

    public func closePanel() {
        panel = nil
    }

    public func start(_ request: LaunchRequest) async {
        guard launchTask == nil else { return }
        failure = await launch(request)
    }

    private func launch(_ request: LaunchRequest) async -> Reason? {
        guard launchTask == nil else { return .busy }
        launching = request.title
        let task = Task { await attempt { _ = try await self.services.sessions.start(request, decisions: self.prompts) } }
        launchTask = task
        let reason = await task.value
        if reason == nil { panel = nil }
        launchTask = nil
        launching = nil
        prompts.dismiss()
        return reason
    }

    public func cancelLaunch() {
        launchTask?.cancel()
        prompts.dismiss()
    }
}
