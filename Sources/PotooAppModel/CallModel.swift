import BurrowCore
import Observation
import PotooBurrow
import PotooInterface

/// The call this device is in, with the games shared in it.
@Observable
public final class CallModel {
    public private(set) var call: RunningCall?
    public private(set) var sharing = Sharing()
    /// Why the last call broke off or sharing couldn't start.
    public var failure: Reason?
    private let voice: any Voice
    private let games: (any GameSharing)?
    private let sessions: any PlaySessions
    private let rooms: any Rooms

    init(voice: any Voice, games: (any GameSharing)?, sessions: any PlaySessions, rooms: any Rooms) {
        self.voice = voice
        self.games = games
        self.sessions = sessions
        self.rooms = rooms
    }

    func follow() async {
        await withTaskGroup { group in
            group.addTask { for await call in self.voice.running { await self.show(call) } }
            if let games {
                group.addTask { for await sharing in games.sharing { await self.show(sharing) } }
            }
        }
    }

    public var isMuted: Bool { call?.isMuted ?? true }

    /// Whether the running game can be shown to the others.
    public func canShare() async -> Bool {
        guard games != nil, call != nil else { return false }
        return await sessions.current()?.capabilities.contains(.sharing) ?? false
    }

    /// Whether those who watch can play along in the running game.
    public func canBePlayedAlong() async -> Bool {
        await sessions.current()?.capabilities.contains(.guests) ?? false
    }

    /// The names people have in the room this voice belongs to, which not all of them are friends in.
    public func seatNames() async -> [PersonRef: String] {
        guard let room = call?.place.room, let state = await rooms.state(of: room) else { return [:] }
        return Dictionary(state.seats.seats.map { ($0.person, $0.name) }) { first, _ in first }
    }

    public func join(_ place: CallPlace) async {
        failure = nil
        await voice.join(place, isMuted: true)
    }

    public func leave() async { await voice.leave() }

    public func setMuted(_ isMuted: Bool) async { await voice.setMuted(isMuted) }

    public func share() async {
        guard let games else { return }
        failure = await attempt { try await games.start() }
    }

    public func stopSharing() async { await games?.stop() }

    public func letPlay(_ viewer: PeerDevice, _ plays: Bool) async {
        guard let games else { return }
        failure = await attempt { try await games.letPlay(viewer, plays) }
    }

    public func watch(_ game: SharedGame) async -> WatchedGame? { await games?.watch(game.from) }

    public func stopWatching() async { await games?.stopWatching() }

    private func show(_ call: RunningCall?) {
        if case .ended(let reason) = call?.phase {
            if let reason { failure = reason }
            self.call = nil
        } else {
            self.call = call
        }
    }

    private func show(_ sharing: Sharing) { self.sharing = sharing }
}
