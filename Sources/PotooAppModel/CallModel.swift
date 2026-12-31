import BurrowCore
import Observation
import PotooBurrow
import PotooInterface

/// The call this device is in, with the games shared in it.
@Observable
public final class CallModel {
    public private(set) var call: RunningCall?
    /// Who is in the call, this device too, and who talks.
    public private(set) var company = CallCompany()
    public private(set) var sharing = Sharing()
    /// The shared game on this device's screen.
    public var watching: SharedGame?
    /// Why the last call broke off or sharing couldn't start.
    public var failure: Reason?
    /// Whether the player asked to talk and hasn't heard back.
    private var isAskingToTalk = false
    private var played: Set<Capability> = []
    private let voice: any Voice
    private let games: (any GameSharing)?
    private let sessions: any PlaySessions

    init(voice: any Voice, games: (any GameSharing)?, sessions: any PlaySessions) {
        self.voice = voice
        self.games = games
        self.sessions = sessions
    }

    func follow() async {
        let changes = sessions.changes()
        await lookAtGame()
        await withTaskGroup { group in
            group.addTask { for await _ in changes { await self.lookAtGame() } }
            group.addTask { for await call in self.voice.running { await self.show(call) } }
            group.addTask { for await company in self.voice.company { await self.show(company) } }
            if let games {
                group.addTask { for await sharing in games.sharing { await self.show(sharing) } }
            }
        }
    }

    public var isMuted: Bool { call?.isMuted ?? true }

    /// Whether the running game can be shown to the others.
    public var canShare: Bool { games != nil && call != nil && played.contains(.sharing) }

    /// Whether those who watch can play along in the running game.
    public var canBePlayedAlong: Bool { played.contains(.guests) }

    public func isTalking(_ peer: PeerDevice) -> Bool { company.talking.contains(peer) }

    public func join(_ place: CallPlace, isMuted: Bool = true) async {
        failure = nil
        await voice.join(place, isMuted: isMuted)
    }

    public func leave() async { await voice.leave() }

    public func setMuted(_ isMuted: Bool) async {
        isAskingToTalk = !isMuted
        await voice.setMuted(isMuted)
    }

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
            if call?.place == self.call?.place { self.call = nil }
        } else {
            if let reason = call?.mutedBecause, isAskingToTalk || reason != self.call?.mutedBecause { failure = reason }
            if call == nil || call?.isMuted == false || call?.mutedBecause != nil { isAskingToTalk = false }
            self.call = call
        }
    }

    private func lookAtGame() async { played = await sessions.current()?.capabilities ?? [] }

    private func show(_ company: CallCompany) { self.company = company }

    private func show(_ sharing: Sharing) {
        self.sharing = sharing
        if let watching, !sharing.offered.contains(where: { $0.from == watching.from }) { self.watching = nil }
    }
}
