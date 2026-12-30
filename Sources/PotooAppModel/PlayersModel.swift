import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class PlayersModel {
    private static let events = Log("burrow.events")
    private static let startup = Log("startup")
    public enum Phase {
        case opening
        case choosing
        case ready(AppModel)
        case movingGames(GamesMoving)
        case removingData
        case failed(Reason)
    }

    public internal(set) var phase = Phase.opening
    public private(set) var players: [Player] = []
    public private(set) var asksAtLaunch = false
    public var failure: Reason?
    public var awaitingRoomExit: Player?
    /// The online identity being set up for a player to add, beside the open one.
    public private(set) var joining: IdentityModel?
    /// The setup guide while it is on screen.
    public var guide: GuideModel? { guides.guide }
    /// Whether the player left the guide for later.
    public var guideWaits: Bool { guides.progress?.standing == .later }

    public let pictures: Pictures
    public let gamesLocation: GamesLocationModel

    let guides: GuideKeeper
    let stacks: any PlayerStacks
    private var opened: OpenedPlayer?
    var opening = false
    private var unopened: (player: Player, route: AppRoute?)?
    @ObservationIgnored private var waitingLinks: [URL] = []
    private var mirroring: Task<Void, Never>?
    private var isStartingToJoin = false
    var settling: Task<Void, Never>?

    public init(stacks: any PlayerStacks) {
        self.stacks = stacks
        pictures = Pictures(photos: stacks.photos)
        gamesLocation = GamesLocationModel(storage: stacks.games)
        guides = GuideKeeper(players: stacks.players)
        guides.ended = { [weak self] in self?.openWaitingLinks() }
        gamesLocation.move = { [weak self] folder in await self?.moveGames(to: folder) }
    }

    public var app: AppModel? {
        if case .ready(let app) = phase { app } else { nil }
    }

    public var moving: GamesMoving? {
        if case .movingGames(let moving) = phase { moving } else { nil }
    }

    public var active: Player? {
        guard let opened = app?.services.player else { return nil }
        return players.first { $0.id == opened }
    }

    public func open(_ url: URL) {
        if let guide {
            if !guide.take(url) { waitingLinks.append(url) }
        } else if let app {
            app.open(url)
        } else {
            waitingLinks.append(url)
        }
    }

    public func start(resuming route: AppRoute? = nil) async {
        await refresh()
        if asksAtLaunch, players.count > 1 {
            phase = .choosing
            return
        }
        let last: Player
        do throws(Reason) {
            last = try await stacks.players.active()
        } catch {
            Self.startup.problem("players not read: \(error)")
            phase = .failed(error)
            return
        }
        await open(last, resuming: route)
    }

    public func openAgain() async {
        guard case .failed = phase else { return }
        phase = .opening
        if let unopened { await open(unopened.player, resuming: unopened.route) } else { await start() }
    }

    public func chooseAfterFailure() {
        guard case .failed = phase, players.count > 1 else { return }
        phase = .choosing
    }

    /// Runs whoever's part of the app is open, for as long as the app does. `serve` hears of each
    /// one first. Calls that come in while nobody's is open are turned away.
    public func run(calls: (any SystemCalls)? = nil, serve: @escaping @MainActor (AppModel) -> Void = { _ in }) async {
        async let list: Void = followList()
        async let parts: Void = followParts(calls: calls, serve: serve)
        _ = await (list, parts)
    }

    private func followList() async {
        for await _ in stacks.players.changes() {
            await refresh()
        }
    }

    private enum Presence: Equatable {
        case opening
        case nobody
        case open(ObjectIdentifier)
    }

    private var presence: Presence {
        switch phase {
        case .opening: .opening
        case .ready(let app): .open(ObjectIdentifier(app))
        case .choosing, .movingGames, .removingData, .failed: .nobody
        }
    }

    private func followParts(calls: (any SystemCalls)?, serve: @escaping @MainActor (AppModel) -> Void) async {
        var running: Task<Void, Never>?
        for await presence in Observations({ self.presence }) {
            running?.cancel()
            running = switch presence {
            case .opening: nil
            case .nobody: Task { await calls?.turnAway() }
            case .open: app.map { app in
                serve(app)
                return Task { await app.run() }
            }
            }
        }
        running?.cancel()
    }

    public func switchBlocker() async -> Reason? {
        guard let services = opened?.services else { return nil }
        return await services.sessions.current() == nil ? nil : .gameRunning
    }

    public func roomsSwitchingLeaves() async -> [RoomRef] {
        await opened?.services.rooms.joined() ?? []
    }

    public func choose(_ player: PlayerID) async {
        guard active?.id != player else { return }
        if let reason = await switchBlocker() {
            failure = reason
            return
        }
        if await roomsSwitchingLeaves().isEmpty {
            await play(as: player)
        } else {
            awaitingRoomExit = players.first { $0.id == player }
        }
    }

    public func leaveRoomsAndSwitch(to player: PlayerID) async {
        awaitingRoomExit = nil
        await play(as: player)
    }

    public func play(as player: PlayerID) async {
        if let reason = await switchBlocker() {
            failure = reason
            return
        }
        guard let target = players.first(where: { $0.id == player }) else { return }
        guard active?.id != player, joining?.player != player else { return }
        await open(target, resuming: nil, keepingDownloads: true)
    }

    public func add(name: String, avatar: PlayerAvatar) async -> Player? {
        await attempt { () async throws(Reason) in try await stacks.players.add(name: name, avatar: avatar) }
    }

    /// Sets up an online identity for a new player while the open one stays open. The player is
    /// added once the identity exists; `fallbackName` names them if it has no name yet.
    public func addOnline(fallbackName: String) async {
        guard joining == nil, !isStartingToJoin, players.count < Player.limit else { return }
        isStartingToJoin = true
        defer { isStartingToJoin = false }
        await settling?.value
        let player = PlayerID.random()
        guard let setup = await attempt({ () async throws(Reason) in try await stacks.setUp(player) }) else { return }
        let model = IdentityModel(adding: IdentityModel.Newcomer(name: fallbackName, avatar: nextAvatar), as: player, setup: setup, players: stacks.players)
        model.onFinish { [weak self] _ in self?.endJoining() }
        model.onGiveUp { [weak self] in self?.endJoining() }
        joining = model
        model.begin()
    }

    private func endJoining() {
        guard let model = joining else { return }
        joining = nil
        settling = Task {
            await model.stopped()
            if let burrow = model.burrow {
                await burrow.close()
            } else {
                await undo(model.player)
            }
            await refresh()
        }
    }

    private func undo(_ player: PlayerID) async {
        do throws(Reason) {
            let removed = try await stacks.forget(player)
            try await stacks.erase(player)
            if !removed { failure = .stillListed }
        } catch {
            failure = error
        }
    }

    public var nextAvatar: PlayerAvatar {
        PlayerAvatar.next(after: players.map(\.avatar))
    }

    @discardableResult
    public func edit(_ player: PlayerID, name: String, avatar: PlayerAvatar) async -> Bool {
        let previous = players.first { $0.id == player }?.avatar.photo
        if active?.id == player, let app, case .ready(let burrow) = app.services.burrow {
            do {
                try await burrow.identity.updateProfile(Profile(name: name, avatar: try await offer(avatar.photo, on: burrow), appFields: [PlayerAvatar.profileField: avatar.profileValue]))
            } catch {
                failure = Reason.unexpected.with(["burrow": String(describing: error)])
                return false
            }
        }
        guard await attempt({ () async throws(Reason) -> Bool in try await stacks.players.edit(player, name: name, avatar: avatar); return true }) != nil else { return false }
        if let previous { pictures.release(previous, usedBy: players) }
        return true
    }

    public func choosePhoto(_ image: Data) async -> PlayerPhoto? {
        await pictures.keep(image)
    }

    public func discardPhoto(_ photo: PlayerPhoto) {
        pictures.release(photo, usedBy: players)
    }

    private func offer(_ photo: PlayerPhoto?, on burrow: Burrow) async throws(BurrowError) -> FileRef? {
        guard let photo else { return nil }
        return try await burrow.files.add(.inPlace(FileLocation(root: AppFolder.pictures.rawValue, path: photo.fileName)), readers: .messageReaders)
    }

    public func setAsksAtLaunch(_ asks: Bool) async {
        _ = await attempt { () async throws(Reason) -> Bool in try await stacks.players.setAsksAtLaunch(asks); return true }
    }

    public func reopen(resuming route: AppRoute?) async {
        guard let active else { return }
        await open(active, resuming: route)
    }

    public func signOut(for purpose: String) async {
        guard let app, case .ready(let burrow) = app.services.burrow else { return }
        if holdsOnlyRoot(burrow) { guard await isOwner(for: purpose) else { return } }
        let player = app.services.player
        let removed: Bool
        do throws(Reason) {
            removed = try await forget(burrow)
            try await stacks.players.setIdentity(nil, of: player)
        } catch {
            failure = error
            return
        }
        await refresh()
        await reopen(resuming: nil)
        if !removed { failure = .stillListed }
    }

    public func remove(_ player: PlayerID, for purpose: String) async {
        guard joining?.player != player else { return }
        await settling?.value
        guard players.count > 1, let target = players.first(where: { $0.id == player }) else {
            failure = .lastPlayer
            return
        }
        if let reason = await switchBlocker() {
            failure = reason
            return
        }
        if target.isOnline, mayHoldOnlyRoot(player) { guard await isOwner(for: purpose) else { return } }
        let returning = active?.id == player ? players.first { $0.id != player } : active
        var removed = true
        var forgotten = !target.isOnline
        if active?.id == player, target.isOnline, case .ready(let burrow)? = app?.services.burrow {
            do throws(Reason) {
                removed = try await forget(burrow)
            } catch {
                failure = error
                return
            }
            forgotten = true
        }
        if let returning, returning.id != active?.id { await open(returning, resuming: nil) }
        guard await attempt({ () async throws(Reason) -> Bool in
            if !forgotten { removed = try await stacks.forget(player) }
            try await stacks.eraseSaves(of: target)
            try await stacks.players.remove(player)
            try await stacks.erase(player)
            return true
        }) != nil else { return }
        await refresh()
        if let photo = target.avatar.photo { pictures.release(photo, usedBy: players) }
        if !removed { failure = .stillListed }
    }

    private func mayHoldOnlyRoot(_ player: PlayerID) -> Bool {
        guard active?.id == player, case .ready(let burrow)? = app?.services.burrow else { return true }
        return holdsOnlyRoot(burrow)
    }

    private func holdsOnlyRoot(_ burrow: Burrow) -> Bool {
        let devices = burrow.identity.devices
        return devices.thisDevice?.isKeeper == true && devices.all.count == 1
    }

    private func isOwner(for purpose: String) async -> Bool {
        await stacks.owner.passes(for: purpose) { failure = $0 }
    }

    func forget(_ burrow: Burrow) async throws(Reason) -> Bool {
        do {
            return try await burrow.identity.forgetThisDevice()
        } catch .notAllowed {
            throw .keeperHasDevices
        } catch {
            throw Reason.unexpected.with(["burrow": String(describing: error)])
        }
    }

    func moveGames(to folder: URL?) async -> Reason? {
        if let reason = await switchBlocker() { return reason }
        guard !opening, let player = active else { return .busy }
        let plan: GamesMove
        do throws(Reason) {
            guard let found = try await stacks.games.plan(to: folder) else { return nil }
            plan = found
        } catch {
            return error
        }
        opening = true
        defer { opening = false }
        let section = await closePart(keepingDownloads: false)
        await stacks.rest()
        let moving = GamesMoving(plan: plan)
        phase = .movingGames(moving)
        let games = stacks.games
        let task = Task { () async -> Reason? in
            do throws(Reason) {
                try await games.move(to: folder) { bytes in Task { @MainActor in moving.report(bytes) } }
                return nil
            } catch {
                return error
            }
        }
        moving.task = task
        let failure = await task.value
        phase = .opening
        await openPart(player, resuming: nil, section: section)
        return failure == .cancelled ? nil : failure
    }

    private func open(_ player: Player, resuming route: AppRoute?, keepingDownloads: Bool = false) async {
        guard !opening else { return }
        opening = true
        defer { opening = false }
        await openPart(player, resuming: route, section: await closePart(keepingDownloads: keepingDownloads))
    }

    func closePart(keepingDownloads: Bool) async -> AppSection? {
        let section = app?.section
        mirroring?.cancel()
        mirroring = nil
        if let opened {
            self.opened = nil
            phase = .opening
            pictures.burrow = nil
            await opened.close(keepingDownloads: keepingDownloads)
        }
        return section
    }

    private func openPart(_ player: Player, resuming route: AppRoute?, section: AppSection?) async {
        await settling?.value
        do throws(Reason) {
            let current = (try? await stacks.players.all())?.first { $0.id == player.id } ?? player
            let opened = try await openStack(current)
            do {
                try await stacks.players.activate(player.id)
            } catch {
                await opened.close(keepingDownloads: false)
                throw error
            }
            self.opened = opened
            unopened = nil
            let app = AppModel(services: opened.services)
            app.reopen = { [weak self] route in Task { await self?.reopen(resuming: route) } }
            app.isGuided = { [weak self] in self?.guide != nil }
            app.notices.mayAsk = { [weak self] in await self?.guides.mayAskForNotices() ?? false }
            if let section { app.section = section }
            await app.appearance.reload()
            await refresh()
            await guides.opened(app)
            phase = .ready(app)
            if case .ready(let burrow) = opened.services.burrow {
                pictures.burrow = burrow
                mirrorProfile(of: burrow, for: player.id)
            }
            if let route { app.open(route) }
            openWaitingLinks()
        } catch {
            Self.startup.problem("player's part not opened: \(error)")
            unopened = (player, route)
            phase = .failed(error)
            await refresh()
        }
    }

    /// Shows the setup guide to a player who asks for it: from its beginning with every page, or
    /// where they left it.
    public func showGuide(continuing: Bool = false) async {
        guard let app else { return }
        await guides.show(app, continuing: continuing)
        openWaitingLinks()
    }

    private func openWaitingLinks() {
        let links = waitingLinks
        waitingLinks = []
        links.forEach(open)
    }

    /// Whether a player is online is what their Burrow says; the player list, which their saves and
    /// iCloud files are opened by, is a second store written after it. When the app ended in
    /// between, the list is completed here and the player opened again as who they are.
    private func openStack(_ player: Player) async throws(Reason) -> OpenedPlayer {
        let opened = try await stacks.open(player)
        guard player.person == nil, case .ready(let burrow) = opened.services.burrow else { return opened }
        var online = player
        online.person = PersonRef(burrow.identity.me)
        do throws(Reason) {
            try await stacks.players.setIdentity(online.person, of: player.id)
        } catch {
            if error == .identityInUse {
                failure = error
                return opened
            }
            await opened.close(keepingDownloads: false)
            throw error
        }
        Self.startup.note("identity=completed")
        await opened.close(keepingDownloads: true)
        return try await stacks.open(online)
    }

    private func mirrorProfile(of burrow: Burrow, for player: PlayerID) {
        let events = burrow.events()
        mirroring = Task { [weak self] in
            await self?.offerPhoto(of: player, on: burrow)
            await self?.adoptProfile(of: burrow, for: player)
            for await event in events {
                Self.events.note(event.logName)
                guard case .profileChanged(let person) = event, person == burrow.identity.me else { continue }
                await self?.adoptProfile(of: burrow, for: player)
            }
        }
    }

    private func offerPhoto(of player: PlayerID, on burrow: Burrow) async {
        guard let photo = players.first(where: { $0.id == player })?.avatar.photo else { return }
        _ = try? await offer(photo, on: burrow)
    }

    private func adoptProfile(of burrow: Burrow, for player: PlayerID) async {
        let profile = await burrow.identity.myProfile()
        guard let current = players.first(where: { $0.id == player }) else { return }
        var avatar = PlayerAvatar(of: profile) ?? current.avatar
        avatar.photo = profile.avatar.map(PlayerPhoto.init)
        if let photo = avatar.photo { pictures.fetch(photo) }
        guard !profile.name.isEmpty, (profile.name, avatar) != (current.name, current.avatar) else { return }
        guard await attempt({ () async throws(Reason) -> Bool in try await stacks.players.edit(player, name: profile.name, avatar: avatar); return true }) != nil else { return }
        if let previous = current.avatar.photo { pictures.release(previous, usedBy: players) }
    }

    private func refresh() async {
        if case .success(let all) = await outcome({ () async throws(Reason) in try await self.stacks.players.all() }) { players = all }
        asksAtLaunch = await stacks.players.asksAtLaunch()
    }

    private func attempt<T>(function: String = #function, _ action: () async throws(Reason) -> T) async -> T? {
        switch await outcome(function: function, action) {
        case .success(let result):
            await refresh()
            return result
        case .failure(let error):
            failure = error
            return nil
        }
    }
}

extension PlayerAvatar {
    static let profileField = "potoo.avatar"

    var profileValue: Data {
        Data("\(animal)/\(color)".utf8)
    }

    public init?(of profile: Profile) {
        guard let value = profile.appFields[Self.profileField] else { return nil }
        self.init(profileValue: value)
    }

    init?(profileValue: Data) {
        let parts = String(decoding: profileValue, as: UTF8.self).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self.init(animal: String(parts[0]), color: String(parts[1]))
    }
}

extension BurrowEvent {
    var logName: String {
        Mirror(reflecting: self).children.first?.label ?? "\(self)"
    }
}
