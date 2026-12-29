import Foundation
import GRDB
import PotooInterface

public actor PlayersModule: Players {
    private let database: any DatabaseWriter
    private let hub = EventHub<PlayersChange>()

    public init(database: any DatabaseWriter, firstName: String) throws(Reason) {
        self.database = database
        do {
            try PlayersTables.migrator().migrate(database)
            try database.write { db in
                guard try PlayersTables.all(db).isEmpty else { return }
                let first = Player(name: firstName, avatar: PlayerAvatar.next(after: []))
                try PlayersTables.insert(first, db)
                try PlayersTables.setActive(first.id, db)
            }
        } catch {
            throw Reason(error)
        }
    }

    public func all() async throws(Reason) -> [Player] {
        try await read(PlayersTables.all)
    }

    public func active() async throws(Reason) -> Player {
        let (id, players) = try await read { db in (try PlayersTables.activeID(db), try PlayersTables.all(db)) }
        guard let player = players.first(where: { $0.id == id }) ?? players.first else { throw .unreadableData }
        return player
    }

    public func add(_ id: PlayerID, name: String, avatar: PlayerAvatar, person: PersonRef?) async throws(Reason) -> Player {
        guard let name = Player.name(name) else { throw .invalidName }
        let player = try await write { db -> Player in
            let players = try PlayersTables.all(db)
            if let person, players.contains(where: { $0.person == person }) { throw Reason.identityInUse }
            guard let slot = Player.freeSlot(among: players) else { throw Reason.tooManyPlayers }
            let player = Player(id: id, name: name, avatar: avatar, person: person, slot: slot)
            try PlayersTables.insert(player, db)
            return player
        }
        hub.send(.players)
        return player
    }

    public func edit(_ player: PlayerID, name: String, avatar: PlayerAvatar) async throws(Reason) {
        guard let name = Player.name(name) else { throw .invalidName }
        try await update(player) { stored, _ in
            stored.name = name
            stored.avatar = avatar
        }
        hub.send(.players)
    }

    public func setIdentity(_ person: PersonRef?, of player: PlayerID) async throws(Reason) {
        try await update(player) { stored, players throws(Reason) in
            if let person, players.contains(where: { $0.person == person && $0.id != player }) { throw .identityInUse }
            stored.person = person
        }
        hub.send(.players)
    }

    public func remove(_ player: PlayerID) async throws(Reason) {
        let newActive = try await write { db -> PlayerID? in
            let players = try PlayersTables.all(db)
            guard players.contains(where: { $0.id == player }) else { throw Reason.notFound }
            guard players.count > 1 else { throw Reason.lastPlayer }
            try PlayersTables.delete(player, db)
            guard try PlayersTables.activeID(db) == player, let next = players.first(where: { $0.id != player }) else { return nil }
            try PlayersTables.setActive(next.id, db)
            return next.id
        }
        if let newActive { hub.send(.active(newActive)) }
        hub.send(.players)
    }

    public func activate(_ player: PlayerID) async throws(Reason) {
        try await write { db in
            guard try PlayersTables.all(db).contains(where: { $0.id == player }) else { throw Reason.notFound }
            try PlayersTables.setActive(player, db)
        }
        hub.send(.active(player))
    }

    public func asksAtLaunch() async -> Bool {
        (try? await database.read(PlayersTables.asksAtLaunch)) ?? false
    }

    public func setAsksAtLaunch(_ asks: Bool) async throws(Reason) {
        try await write { db in try PlayersTables.setAsksAtLaunch(asks, db) }
        hub.send(.players)
    }

    public func guide() async -> GuideProgress {
        (try? await database.read(PlayersTables.guide)) ?? .inUse
    }

    public func setGuide(_ progress: GuideProgress) async throws(Reason) {
        try await write { db in try PlayersTables.setGuide(progress, db) }
    }

    public nonisolated func changes() -> AsyncStream<PlayersChange> { hub.subscribe() }

    private func update(_ player: PlayerID, _ change: @escaping @Sendable (inout Player, [Player]) throws(Reason) -> Void) async throws(Reason) {
        try await write { db in
            let players = try PlayersTables.all(db)
            guard var stored = players.first(where: { $0.id == player }) else { throw Reason.notFound }
            try change(&stored, players)
            try PlayersTables.save(stored, db)
        }
    }

    private func read<T: Sendable>(_ body: @Sendable (Database) throws -> T) async throws(Reason) -> T {
        do {
            return try await database.read(body)
        } catch {
            throw Reason(error)
        }
    }

    private func write<T: Sendable>(_ body: @Sendable (Database) throws -> T) async throws(Reason) -> T {
        do {
            return try await database.write(body)
        } catch {
            throw Reason(error)
        }
    }
}
