import Foundation

/// Folders the app keeps its own files in.
public enum AppFolder: String, Hashable, Sendable, CaseIterable {
    /// Installed builds, with their downloads in progress inside, so the final switch is a
    /// rename on one volume and cleanup covers both.
    case installs
    case media
    /// Save snapshots, the player's way back; only the saves module's own retention removes them.
    case snapshots
    /// Game covers fetched from build hosts, named by digest; one that goes missing is fetched again.
    case covers
    /// Build hosts' game lists that are too long for a message, named by host and file id; one
    /// that goes missing is fetched again.
    case catalogs
    /// Photos, videos and files of moments and chats fetched from friends, named by file id; old
    /// ones are removed, and one that goes missing is fetched again.
    case attachments
    /// Photos people use as their pictures, named by digest: a player's own are kept only here,
    /// a friend's are fetched again when missing.
    case pictures
    /// Cleared freely: capture sessions, scratch files.
    case temporary
}

/// Files and space.
public protocol AppStorage: Sendable {
    func folder(_ folder: AppFolder) -> URL
    /// The free space on the volume `folder` is on, which a write can really use.
    func availableBytes(in folder: AppFolder) async throws(Reason) -> Int64
}

public enum FreeSpace {
    /// Space kept free beyond what a download or a move needs, so a volume never fills to the last byte.
    public static let reserve: Int64 = 512 * 1024 * 1024
}

/// What a notification is about. Each kind has its own switch, but
/// for security warnings, which always come, and its own buttons on the
/// notification, under the kind's raw value as the category.
public enum NoticeKind: String, Codable, Hashable, Sendable, CaseIterable {
    case message
    case call
    case unsent = "not-sent"
    case invitation
    case friendRequest = "friend-request"
    case friendAccepted = "friend-accepted"
    case roomChat = "room-chat"
    case roomRequest = "room-request"
    case comment
    case groupAdded = "group-added"
    case deviceRequest = "device-request"
    case game
    case security

    public var hasSwitch: Bool { self != .security }
}

/// A local notification. A thread shows one at a time: posting again under the same thread
/// replaces it. Tapping it opens `link`, which the app layer routes like any other entry point;
/// `action` is where its kind's own button leads, as joining the room an invitation is for.
public struct AppNotification: Hashable, Sendable {
    /// Under which names a shown notification carries `link` and `action`.
    public static let linkKey = "link"
    public static let actionKey = "action"

    public var thread: String
    public var kind: NoticeKind
    public var title: String
    public var subtitle: String?
    public var body: String
    public var link: URL?
    public var action: URL?
    /// How long the system waits before it shows it, also while the app isn't running any more.
    public var delay: Duration

    public init(thread: String, kind: NoticeKind, title: String, subtitle: String? = nil, body: String, link: URL? = nil, action: URL? = nil, delay: Duration = .zero) {
        self.thread = thread
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.link = link
        self.action = action
        self.delay = delay
    }
}

/// Whether the system shows the app's notifications.
public enum NoticePermission: Hashable, Sendable {
    case undecided
    case allowed
    case denied
}

public protocol Notifier: Sendable {
    /// Shows `notification` if the player allowed notifications, replacing what its thread showed.
    func post(_ notification: AppNotification) async
    /// Takes away what `thread` shows or is about to show, from Notification Center too.
    func withdraw(_ thread: String) async
    /// The number on the app's icon; none at 0.
    func badge(_ count: Int) async
    func permission() async -> NoticePermission
    /// Asks the player while they haven't decided; after that it returns their answer, which
    /// only the system's settings change.
    func askPermission() async -> NoticePermission
    /// The address Apple's notification service has for this device, now and each time the system
    /// tells it again; none on a copy that isn't signed for it.
    func pushTokens() async -> AsyncStream<Data>
}

/// The device's thermal state; a hot device makes the engine drop to normal performance.
public enum ThermalState: Int, Hashable, Sendable, Comparable {
    case nominal, fair, serious, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public protocol DeviceStatus: Sendable {
    var device: DeviceInfo { get }
    func thermalState() async -> ThermalState
    func thermalChanges() -> AsyncStream<ThermalState>
    /// Whether the device has a network path at all: the current answer first, then each change.
    func connectivity() -> AsyncStream<Bool>
}

/// A connected game controller.
public struct ControllerInfo: Hashable, Sendable {
    public var id: String
    public var name: String
    /// The buttons it has, by GameController element name; mapping editors list these.
    public var buttons: [String]

    public init(id: String, name: String, buttons: [String]) {
        self.id = id
        self.name = name
        self.buttons = buttons
    }
}

public protocol GameControllers: Sendable {
    func connected() async -> [ControllerInfo]
    func changes() -> AsyncStream<[ControllerInfo]>
}

/// Draws players' pictures for what shows them outside the app's own screens, as a game's
/// user picture.
public protocol PlayerPictures: Sendable {
    /// The picture as a square JPEG `side` pixels wide, or nil where nothing can draw.
    func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data?
    /// The same picture with the ring of a device colour (`DeviceRing.colors`) around its edge, as
    /// a square JPEG of the same size, or nil where nothing can draw.
    func ringed(_ jpeg: Data, ring: String) async -> Data?
}

/// The photos on this device: each a square JPEG `PlayerPhoto.side` wide, in the pictures folder
/// under its `fileName`, whether chosen here or fetched from a friend.
public protocol PlayerPhotos: Sendable {
    /// The square JPEG a picked image becomes, `PlayerPhoto.side` pixels wide and cut from its
    /// middle, or nil where the image can't be read or nothing can cut it.
    func prepare(_ image: Data) async -> Data?
    func keep(_ jpeg: Data, as photo: PlayerPhoto) throws(Reason)
    /// The photo's bytes, or nil while its file isn't here.
    func jpeg(of photo: PlayerPhoto) -> Data?
    func remove(_ photo: PlayerPhoto)
}

/// Makes sure the person at the device is its owner before something only they may see is shown.
public protocol OwnerCheck: Sendable {
    /// Asks for Face ID, Touch ID or the device's passcode or password, telling the person the
    /// `purpose`. Throws `.cancelled` when they stop or don't pass, and `.devicePasscodeNeeded`
    /// where the device has no passcode to ask for.
    func confirm(for purpose: String) async throws(Reason)
}

/// Whether the system opens the app when the person logs in.
public enum LoginItem: Hashable, Sendable {
    case off
    /// The player still has to allow it in System Settings, or turned it off there.
    case needsApproval
    case on
}

/// Keeps the app there without a window, so that it can ring the player's other devices.
public protocol Standby: Sendable {
    func setOpensAtLogin(_ on: Bool) async throws(Reason)
    func loginItem() async -> LoginItem
    /// Asks the system not to slow the app down while nobody sees it. The Mac may still sleep.
    func keepRunning(_ on: Bool) async
}

/// The system services the app layer and modules use, gathered once at startup.
public struct SystemServices: Sendable {
    public var storage: any AppStorage
    public var notifier: any Notifier
    public var device: any DeviceStatus
    public var controllers: any GameControllers
    public var pictures: any PlayerPictures
    public var photos: any PlayerPhotos
    public var owner: any OwnerCheck
    /// Nil where the system has no call screen for apps, as on a Mac.
    public var calls: (any SystemCalls)?
    /// Nil but on a Mac.
    public var standby: (any Standby)?
    /// All this copy asks the system for, in the order they are shown.
    public var permissions: [Permission]

    public init(storage: any AppStorage, notifier: any Notifier, device: any DeviceStatus, controllers: any GameControllers, pictures: any PlayerPictures, photos: any PlayerPhotos, owner: any OwnerCheck, calls: (any SystemCalls)? = nil, standby: (any Standby)? = nil, permissions: [Permission] = []) {
        self.storage = storage
        self.notifier = notifier
        self.device = device
        self.controllers = controllers
        self.pictures = pictures
        self.photos = photos
        self.owner = owner
        self.calls = calls
        self.standby = standby
        self.permissions = permissions
    }
}
