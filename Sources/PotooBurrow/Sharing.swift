import BurrowCore
import Foundation
import PotooInterface

/// A game someone else in the call shares.
public struct SharedGame: Hashable, Sendable {
    public var from: PeerDevice
    public var title: TitleID
    public var name: String
    /// It can't be watched while the two devices reach each other only through a relay.
    public var needsDirectPath: Bool

    public init(from: PeerDevice, title: TitleID, name: String, needsDirectPath: Bool = false) {
        self.from = from
        self.title = title
        self.name = name
        self.needsDirectPath = needsDirectPath
    }
}

/// The game this device shares.
public struct OwnShare: Hashable, Sendable {
    public var title: TitleID
    public var viewers: [PeerDevice]
    /// The viewers who play along with their own controllers.
    public var players: Set<PeerDevice>

    public init(title: TitleID, viewers: [PeerDevice] = [], players: Set<PeerDevice> = []) {
        self.title = title
        self.viewers = viewers
        self.players = players
    }
}

public struct Sharing: Hashable, Sendable {
    /// What the others share, in the call this device is in.
    public var offered: [SharedGame]
    public var own: OwnShare?

    public init(offered: [SharedGame] = [], own: OwnShare? = nil) {
        self.offered = offered
        self.own = own
    }
}

public enum PictureCodec: UInt8, Sendable {
    case hevc = 1
    case h264 = 2
}

/// One encoded picture with what a decoder needs to begin at any whole one.
public struct SharedPicture: Hashable, Sendable {
    public var codec: PictureCodec
    public var parameterSets: [Data]
    public var isWhole: Bool
    /// The picture's units, each after its length in four bytes.
    public var bytes: Data

    public init(codec: PictureCodec, parameterSets: [Data], isWhole: Bool, bytes: Data) {
        self.codec = codec
        self.parameterSets = parameterSets
        self.isWhole = isWhole
        self.bytes = bytes
    }
}

/// A shared game on this device's screen. Its sound plays with the call.
public struct WatchedGame: Sendable {
    /// Begins with a whole picture, and ends with the share.
    public var pictures: AsyncStream<SharedPicture>
    /// For a screen that lost its place, such as after the app was in the background.
    public var askForWholePicture: @Sendable () -> Void
    /// Whether the sharer lets this device play along, the current answer first.
    public var mayPlay: AsyncStream<Bool>
    /// Hands over what this device's controller holds. The sharer lets everything go after 150 ms
    /// without word, so say it again while it stays the same.
    public var hold: @Sendable (PadState) -> Void

    public init(pictures: AsyncStream<SharedPicture>, askForWholePicture: @escaping @Sendable () -> Void, mayPlay: AsyncStream<Bool> = AsyncStream { $0.finish() }, hold: @escaping @Sendable (PadState) -> Void = { _ in }) {
        self.pictures = pictures
        self.askForWholePicture = askForWholePicture
        self.mayPlay = mayPlay
        self.hold = hold
    }
}

/// Showing the running game to the others in a call, and watching theirs.
public protocol GameSharing: Sendable {
    /// The current value first.
    var sharing: AsyncStream<Sharing> { get }
    /// Shares the running game until it ends, the call ends or the app goes to the background.
    /// `callDropped` outside a call, `sessionEnded` when nothing runs.
    func start() async throws(Reason)
    func stop() async
    /// Has a viewer play along in the shared game, or stops that. `engineTooOldForGuests` for a build that can't.
    func letPlay(_ viewer: PeerDevice, _ plays: Bool) async throws(Reason)
    /// Nil when the game isn't shared any more. One game at a time: watching another ends the first.
    func watch(_ sharer: PeerDevice) async -> WatchedGame?
    func stopWatching() async
}
