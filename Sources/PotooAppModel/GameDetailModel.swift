import Foundation
import Observation
import PotooInterface

@Observable
public final class GameDetailModel {
    public struct Source: Hashable, Sendable {
        public var version: HostGame.Version?
        public var addOns: [String]
    }

    /// A friend's room for this game and what keeps this device out of it, if anything.
    public struct FriendRoomEntry: Hashable, Sendable {
        public var room: FriendRoom
        public var mismatch: RoomCompatibility.Part?
        public var unavailable: Reason?
        public var isJoinable: Bool { mismatch == nil && unavailable == nil && room.players < room.capacity }
    }

    public let title: TitleID
    public private(set) var game: Game?
    public private(set) var source: Source?
    public private(set) var playTime = Duration.zero
    /// Whether this game can be played with others from this device, so the page offers it.
    public private(set) var playsTogether = false
    public private(set) var friendRooms: [FriendRoomEntry] = []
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

    public func follow() async {
        let library = services.library.changes()
        let installer = services.installer.changes()
        let sessions = services.sessions.changes()
        let client = services.buildClient.changes()
        let covers = services.covers.changes()
        let rooms = services.rooms.changes()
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
            group.addTask { for await change in rooms where change == .friendRooms { await self.reloadFriendRooms() } }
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
        await reloadFriendRooms()
        isLoaded = true
    }

    public func install() async {
        failure = await attempt { try await self.services.installer.prepare(self.title, on: nil) }
    }

    public func cancel() async {
        await services.installer.cancel(title)
    }

    private func source(of item: LibraryItem) async -> Source? {
        guard let choice = item.choice else { return nil }
        let game = await services.buildClient.catalog(of: choice.host)?.games.first { $0.title == title }
        return Source(
            version: game?.versions.first { $0.update == choice.update },
            addOns: game?.dlc.filter { choice.dlc.contains($0.digest) }.map(\.name) ?? []
        )
    }

    private func reloadFriendRooms() async {
        guard game?.install.launch.isAvailable == true, case .choose(let options) = await services.sessions.play(title) else {
            playsTogether = false
            friendRooms = []
            return
        }
        playsTogether = true
        guard options.together.isAvailable, let compatibility = try? await services.roomCompatibility(of: title) else {
            friendRooms = []
            return
        }
        var entries: [FriendRoomEntry] = []
        for room in await services.rooms.friendRooms(title: title) {
            var unavailable: Reason?
            if case .unavailable(let reason) = await services.rooms.availability(of: room.pass) { unavailable = reason }
            entries.append(FriendRoomEntry(room: room, mismatch: compatibility.difference(from: room.pass.compatibility), unavailable: unavailable))
        }
        friendRooms = entries
    }
}
