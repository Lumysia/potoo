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

        public enum Opening: Hashable, Sendable {
            case choices
            case together
            case room(RoomRef)
        }
    }

    public private(set) var panel: Panel? {
        didSet {
            if panel?.title != oldValue?.title || panel?.options.together.isAvailable != true {
                friendRooms = []
            }
            if panel == nil {
                invitee = nil
                roomToShow = nil
            }
        }
    }
    public private(set) var invitee: InviteChat?
    public private(set) var launching: TitleID?
    public private(set) var friendRooms: [FriendRoomEntry] = []
    public private(set) var hostedRoom: RoomState?
    public private(set) var missedRooms: [RoomRef: Reason] = [:]
    public var roomToShow: RoomRef?
    public var roomInTheWay: RoomState?
    public private(set) var overlay: InGameOverlayModel?
    public private(set) var now: NowPlaying?
    public private(set) var chat: RoomChatModel?
    public var failure: Reason?
    /// The names of the mods the running game is playing without.
    public var modsLeftOut: [String]?
    public let prompts: LaunchPrompts
    private var launchTask: Task<Reason?, Never>?
    private var openingOverlay = false

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
        prompts = LaunchPrompts { .init(of: $0, services: services) }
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

    public func playTogether(_ title: TitleID, inviting chat: InviteChat? = nil) async {
        guard case .choose(let options) = await action(for: title) else {
            await play(title)
            return
        }
        let name = await services.library.item(title)?.entry.name.resolved() ?? title.rawValue
        panel = Panel(title: title, name: name, options: options, opening: .together)
        invitee = chat
    }

    public func playableTogether(_ games: [Game]) async -> [Game] {
        var playable: [Game] = []
        for game in games {
            if case .choose = await action(for: game.id) { playable.append(game) }
        }
        return playable
    }

    /// Whether the panel's game can be played with others. An identity that opened after the panel
    /// did counts.
    public var together: Availability {
        guard let panel else { return .unavailable(.noOnlineIdentity) }
        return services.burrow.ready == nil ? panel.options.together : .available
    }

    public var hostedFriendRoom: RoomState? {
        guard let hostedRoom, case .friends = hostedRoom.kind else { return nil }
        return hostedRoom
    }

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

    public func playOnLocalNetwork() async {
        guard let request = panel?.options.localNetwork else { return }
        await start(request)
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

    public func join(_ pass: RoomPass, as title: TitleID? = nil) async -> Reason? {
        guard await services.burrow.awaited() else { return nil }
        if await services.rooms.seated()?.id == pass.room {
            await showRoom(pass.room)
            return nil
        }
        if case .unavailable(let reason) = await services.rooms.availability(of: pass) {
            missedRooms[pass.room] = Self.endsInvitation(reason) ? reason : nil
            return reason
        }
        let title = await services.game(joining: pass, preferring: title ?? panel?.title) ?? pass.title
        let reason = await enter(.pass(pass), of: .friends, playing: title, fitting: pass.compatibility)
        missedRooms[pass.room] = reason.flatMap { Self.endsInvitation($0) ? $0 : nil }
        return reason
    }

    private func enter(_ entry: RoomEntry, of kind: RoomState.Kind, playing title: TitleID, fitting needed: RoomCompatibility) async -> Reason? {
        switch await action(for: title) {
        case .unavailable(let reason): return reason
        case .start: return .unsupported
        case .choose: break
        }
        do throws(Reason) {
            let seat = try await services.sessions.seat(for: title, in: kind)
            if let mismatch = seat.compatibility.mismatch(with: needed) { return mismatch }
            await showRoom(try await services.rooms.enter(entry, as: seat).id)
            return nil
        } catch {
            return error
        }
    }

    private static func endsInvitation(_ reason: Reason) -> Bool {
        [Reason.roomClosed.code, Reason.roomUnreachable.code, Reason.inviteExpired.code].contains(reason.code)
    }

    public func openRoom(access: RoomAccess, capacity: Int) async -> RoomRef? {
        await opened { () async throws(Reason) in try await self.services.rooms.open(try await self.spec(capacity: capacity, access: access), as: try await self.hostSeat(in: .friends)) }
    }

    public func openPublicRoom(capacity: Int) async -> RoomRef? {
        await opened { () async throws(Reason) in try await self.services.rooms.openPublic(try await self.spec(capacity: capacity), as: try await self.hostSeat(in: .public), consented: true) }
    }

    private func opened(_ open: () async throws(Reason) -> RoomState) async -> RoomRef? {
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

    public func refreshHostedRoom() async {
        hostedRoom = await services.rooms.hosted()
    }

    public func showRoom(_ id: RoomRef) async {
        guard let room = await services.rooms.state(of: id), !room.isClosed else {
            failure = .roomClosed
            return
        }
        let title = room.ownTitle
        switch await action(for: title) {
        case .choose(let options):
            roomToShow = panel?.title == title ? id : nil
            panel = Panel(title: title, name: room.gameName, options: options, opening: .room(room.id))
        case .unavailable(let reason): failure = reason
        case .start: break
        }
    }

    public func bringForward() async {
        guard now?.isStarting != true else { return }
        do throws(Reason) {
            try await services.sessions.bringForward()
        } catch {
            failure = error
        }
    }

    public func quit() async {
        await services.sessions.stop()
    }

    private var newestReload = 0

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
                    case .chat(let room): await self.reloadChat(of: room)
                    case .diagnostics, .publicRooms, .friendRooms: break
                    }
                }
            }
        }
    }

    private func reloadNow() async {
        newestReload += 1
        let reload = newestReload
        let session = await services.sessions.current()
        let room = if let id = session?.room { await services.rooms.state(of: id) } else { await services.rooms.seated() }
        guard reload == newestReload else { return }
        now = NowPlaying.make(session: session, room: room)
        let open = room.flatMap { $0.isClosed ? nil : $0.id }
        if chat?.room != open {
            chat = open.map { RoomChatModel(room: $0, services: services) }
            await chat?.reload()
        }
    }

    private func reloadChat(of room: RoomRef) async {
        guard let chat, chat.room == room else { return }
        await chat.reload()
    }

    public func closeHostedRoom(_ room: RoomRef) async {
        roomInTheWay = nil
        await services.rooms.close(room)
        await refreshHostedRoom()
    }

    public func followPanel() async {
        let changes = services.rooms.changes()
        await reloadPanel()
        if services.burrow.opened == nil {
            for await isOpen in Observations({ self.services.burrow.opened != nil }) where isOpen { break }
            await reloadPanel()
        }
        for await change in changes {
            switch change {
            case .friendRooms: await reloadPanel()
            case .state, .closed: await refreshHostedRoom()
            case .diagnostics, .chat, .publicRooms: break
            }
        }
    }

    private func reloadPanel() async {
        await refreshHostedRoom()
        guard let panel, together.isAvailable else { return }
        let entries = await services.friendRoomEntries(for: panel.title)
        guard !Task.isCancelled, self.panel == panel else { return }
        friendRooms = entries
    }

    public func publicRooms() async -> [PublicRoomListing] {
        guard let panel, let spec = try? await spec(capacity: 0) else { return [] }
        return await services.rooms.publicRooms(title: panel.title, compatibility: spec.compatibility)
    }

    public func hide(_ listing: PublicRoomListing) async {
        await services.rooms.hide(listing)
    }

    public func join(_ listing: PublicRoomListing) async {
        failure = await enter(.publicRoom(listing, consented: true), of: .public, playing: panel?.title ?? listing.details.title, fitting: listing.details.compatibility)
    }

    private func spec(capacity: Int, access: RoomAccess = .allFriends) async throws(Reason) -> RoomSpec {
        guard let panel else { throw .notFound }
        let compatibility = try await services.sessions.compatibility(of: panel.title)
        return RoomSpec(title: panel.title, gameName: panel.name, compatibility: compatibility, services: panel.options.services, capacity: capacity, access: access)
    }

    private func hostSeat(in kind: RoomState.Kind) async throws(Reason) -> SeatRequest {
        guard let panel else { throw .notFound }
        return try await services.sessions.seat(for: panel.title, in: kind)
    }

    public func start(in room: RoomRef) async {
        guard let title = await services.rooms.state(of: room)?.ownTitle else {
            failure = .roomClosed
            return
        }
        await start(LaunchRequest(title: title, room: room))
    }

    public func room(_ id: RoomRef) -> RoomModel {
        RoomModel(id: id, services: services)
    }

    public func followOverlay() async {
        for await change in services.sessions.changes() {
            switch change {
            case .overlayRequested(let session):
                await openOverlay(over: session)
            case .modsNotStarted(_, let title, let mods):
                let names = await services.workshop.items(for: title).filter { mods.contains($0.id) }.map { $0.entry.name.resolved() }
                if !names.isEmpty { modsLeftOut = names }
            case .ended(let record) where record.session == overlay?.id:
                overlay = nil
            default:
                break
            }
        }
    }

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

    public func openOverlay(at path: [InGameOverlayModel.Page]) async {
        await openOverlay()
        overlay?.path = path
    }

    public func closeOverlay() async {
        guard overlay != nil else { return }
        overlay = nil
        await services.sessions.showOverlay(false)
    }

    private func scanAmiibo(_ file: URL) async throws(Reason) {
        try await services.sessions.scanAmiibo(file)
        await closeOverlay()
    }

    public func takeScreenshot() async {
        guard let overlay, await overlay.takeScreenshot() else { return }
        await closeOverlay()
    }

    public func closePanel() {
        panel = nil
    }

    public func start(_ request: LaunchRequest) async {
        guard launchTask == nil, await mayStart() else { return }
        failure = await launch(request)
    }

    /// Whether another device has a newer save or still runs the game is heard through the identity,
    /// so a player whose saves sync waits for it unless they choose not to.
    private func mayStart() async -> Bool {
        guard services.burrow.opened == nil, let choice = await services.saveSync?.state().choice, choice != .thisDevice else { return true }
        return await services.burrow.awaited(canGoOn: true)
    }

    private func launch(_ request: LaunchRequest) async -> Reason? {
        guard launchTask == nil else { return .busy }
        launching = request.title
        let task = Task { await attempt { _ = try await self.services.sessions.start(request, decisions: self.prompts) } }
        launchTask = task
        let reason = await task.value
        if reason == nil {
            await reloadNow()
            panel = nil
        }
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
