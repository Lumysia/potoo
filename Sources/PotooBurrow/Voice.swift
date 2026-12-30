import BurrowCore
import Foundation
import PotooInterface

/// Where people talk to each other.
public enum CallPlace: Hashable, Sendable {
    /// A call in a chat, which rings for the others.
    case chat(Scope)
    /// The voice of a room this device sits in. Nobody is rung, and it stays open for whoever comes.
    case room(RoomRef)

    public var scope: Scope? {
        if case .chat(let scope) = self { scope } else { nil }
    }

    public var room: RoomRef? {
        if case .room(let room) = self { room } else { nil }
    }
}

/// The voice call this device is in.
public struct RunningCall: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case connecting
        case connected
        /// The last value of a call; the reason is there when it broke off.
        case ended(Reason?)
    }

    public var place: CallPlace
    public var phase: Phase
    public var isMuted: Bool
    /// Why the microphone stayed off or went off although the player wants to talk.
    public var mutedBecause: Reason?

    public var scope: Scope? { place.scope }

    public init(place: CallPlace, phase: Phase, isMuted: Bool, mutedBecause: Reason? = nil) {
        self.place = place
        self.phase = phase
        self.isMuted = isMuted
        self.mutedBecause = mutedBecause
    }
}

/// Who is in the call this device is in, this device too, and how they are heard now.
public struct CallCompany: Hashable, Sendable {
    public var people: [VoicePerson]
    public var talking: Set<PeerDevice>
    /// When the first of the others was reached; in a room, when this device came in.
    public var since: Date?

    public init(people: [VoicePerson] = [], talking: Set<PeerDevice> = [], since: Date? = nil) {
        self.people = people
        self.talking = talking
        self.since = since
    }
}

/// Speaking and listening in one call at a time.
public protocol Voice: Sendable {
    /// The call this device is in, the current one first. Joining another ends the first, so the
    /// place may change without a nil between.
    var running: AsyncStream<RunningCall?> { get }
    /// The current value first, empty outside a call.
    var company: AsyncStream<CallCompany> { get }
    /// Starts joining, with the audio session configured but not switched on. Returns once that is
    /// done; how it goes on, a failure too, is in `running`.
    func join(_ place: CallPlace, isMuted: Bool) async
    func leave() async
    func setMuted(_ isMuted: Bool) async
    /// The system switched the audio session on, so sound may run now.
    func audioActivated() async
    func audioDeactivated() async
}

extension Voice {
    public func join(_ scope: Scope, isMuted: Bool) async { await join(.chat(scope), isMuted: isMuted) }
}
