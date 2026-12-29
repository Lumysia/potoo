import Foundation
import PotooInterface

public actor FakePlayers: Players {
    private var players: [Player]
    private var activeID: PlayerID
    private var asks = false
    private var progress: GuideProgress
    private let hub = EventHub<PlayersChange>()

    public init(_ players: [Player] = [Player(name: "Player 1", avatar: PlayerAvatar.next(after: []))], guide: GuideProgress = .inUse) {
        precondition(!players.isEmpty)
        self.players = players
        activeID = players[0].id
        progress = guide
    }

    public func all() -> [Player] { players }

    public func active() -> Player {
        players.first { $0.id == activeID } ?? players[0]
    }

    public func add(_ id: PlayerID, name: String, avatar: PlayerAvatar, person: PersonRef?) throws(Reason) -> Player {
        guard let name = Player.name(name) else { throw .invalidName }
        if let person, players.contains(where: { $0.person == person }) { throw .identityInUse }
        guard let slot = Player.freeSlot(among: players) else { throw .tooManyPlayers }
        let player = Player(id: id, name: name, avatar: avatar, person: person, slot: slot)
        players.append(player)
        hub.send(.players)
        return player
    }

    public func edit(_ player: PlayerID, name: String, avatar: PlayerAvatar) throws(Reason) {
        guard let name = Player.name(name) else { throw .invalidName }
        let index = try index(of: player)
        players[index].name = name
        players[index].avatar = avatar
        hub.send(.players)
    }

    public func setIdentity(_ person: PersonRef?, of player: PlayerID) throws(Reason) {
        let index = try index(of: player)
        if let person, players.contains(where: { $0.person == person && $0.id != player }) { throw .identityInUse }
        players[index].person = person
        hub.send(.players)
    }

    public func remove(_ player: PlayerID) throws(Reason) {
        let index = try index(of: player)
        guard players.count > 1 else { throw .lastPlayer }
        players.remove(at: index)
        if activeID == player {
            activeID = players[0].id
            hub.send(.active(activeID))
        }
        hub.send(.players)
    }

    public func activate(_ player: PlayerID) throws(Reason) {
        _ = try index(of: player)
        activeID = player
        hub.send(.active(player))
    }

    public func asksAtLaunch() -> Bool { asks }

    public func setAsksAtLaunch(_ asks: Bool) {
        self.asks = asks
        hub.send(.players)
    }

    public func guide() -> GuideProgress { progress }

    public func setGuide(_ progress: GuideProgress) {
        self.progress = progress
    }

    public nonisolated func changes() -> AsyncStream<PlayersChange> { hub.subscribe() }

    private func index(of player: PlayerID) throws(Reason) -> Int {
        guard let index = players.firstIndex(where: { $0.id == player }) else { throw .notFound }
        return index
    }
}
