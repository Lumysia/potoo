import BurrowCore
import PotooInterface

/// The voice call this device is in.
public struct RunningCall: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        case connecting
        case connected
        /// The last value of a call; the reason is there when it broke off.
        case ended(Reason?)
    }

    public var scope: Scope
    public var phase: Phase
    public var isMuted: Bool
    /// Why the microphone stayed off or went off although the player wants to talk.
    public var mutedBecause: Reason?

    public init(scope: Scope, phase: Phase, isMuted: Bool, mutedBecause: Reason? = nil) {
        self.scope = scope
        self.phase = phase
        self.isMuted = isMuted
        self.mutedBecause = mutedBecause
    }
}

/// Speaking and listening in one call at a time.
public protocol Voice: Sendable {
    /// The call this device is in, the current one first. Joining another ends the first, so the
    /// scope may change without a nil between.
    var running: AsyncStream<RunningCall?> { get }
    /// Starts joining, with the audio session configured but not switched on. Returns once that is
    /// done; how it goes on, a failure too, is in `running`.
    func join(_ scope: Scope, isMuted: Bool) async
    func leave() async
    func setMuted(_ isMuted: Bool) async
    /// The system switched the audio session on, so sound may run now.
    func audioActivated() async
    func audioDeactivated() async
}
