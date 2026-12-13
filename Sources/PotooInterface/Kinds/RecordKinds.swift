import Foundation

/// A game in the person's library. Removing it keeps a record marked removed, so the removal syncs.
public struct LibraryEntry: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.library-entry", version: 1, category: .record(.latestPerKey, .own))

    public var title: TitleID
    public var name: String
    /// The build host it came from.
    public var host: PersonID
    public var added: Date
    public var removed: Bool
    /// The cover image the host offered when the game was added.
    public var cover: Digest?

    public init(title: TitleID, name: String, host: PersonID, added: Date, removed: Bool = false, cover: Digest? = nil) {
        self.title = title
        self.name = name
        self.host = host
        self.added = added
        self.removed = removed
        self.cover = cover
    }

    public var recordKey: String { title.rawValue }
}

/// A game's membership in one of the person's collections; favourites are the collection `favorites`.
public struct CollectionMembership: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.collection-membership", version: 1, category: .record(.addRemoveSet, .own))
    public static let favorites = "favorites"

    public var collection: String
    public var title: TitleID

    public init(collection: String, title: TitleID) {
        self.collection = collection
        self.title = title
    }

    public var recordKey: String { "\(collection)/\(title.rawValue)" }
}

/// A mod chosen for a game, pinned to one version of its entry.
public struct ModSelection: Codable, Hashable, Sendable {
    public var entry: WorkshopEntryID
    public var version: Int
    public var kind: WorkshopKindID
    public var files: [Digest]

    public init(entry: WorkshopEntryID, version: Int, kind: WorkshopKindID, files: [Digest]) {
        self.entry = entry
        self.version = version
        self.kind = kind
        self.files = files
    }
}

/// Whose user id a game uses, the same on all of the person's devices, so a save that names a
/// user (an island tied to its resident) keeps working on each of them.
public struct SavePolicy: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.save-policy", version: 1, category: .record(.latestPerKey, .own))

    public var title: TitleID
    public var userIDs: UserIDPolicy
    /// The upper half of the console user id (16 hex digits) the game's save already names; it
    /// wins over `userIDs` on every device. Nil lets `userIDs` decide.
    public var consoleUser: String?
    public var chosen: Date

    public init(title: TitleID, userIDs: UserIDPolicy = .perDevice, consoleUser: String? = nil, chosen: Date) {
        self.title = title
        self.userIDs = userIDs
        self.consoleUser = consoleUser
        self.chosen = chosen
    }

    /// The policy of a title nobody chose one for.
    public static func standard(for title: TitleID) -> SavePolicy {
        SavePolicy(title: title, chosen: .distantPast)
    }

    /// Whether `consoleUser` is a usable id: 16 hex digits.
    public var hasValidConsoleUser: Bool {
        consoleUser.map { $0.count == 16 && $0.allSatisfy(\.isHexDigit) } ?? true
    }

    public var recordKey: String { title.rawValue }
}

/// How the person wants to play a game, on all their devices: version, DLC and mods in order.
/// Each device resolves it into a fixed build manifest for itself.
public struct PlayChoice: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.play-choice", version: 1, category: .record(.latestPerKey, .own))

    public var title: TitleID
    public var host: PersonID
    public var base: Digest
    public var update: Digest?
    public var dlc: [Digest]
    public var mods: [ModSelection]
    public var chosen: Date

    public init(title: TitleID, host: PersonID, base: Digest, update: Digest? = nil, dlc: [Digest] = [], mods: [ModSelection] = [], chosen: Date) {
        self.title = title
        self.host = host
        self.base = base
        self.update = update
        self.dlc = dlc
        self.mods = mods
        self.chosen = chosen
    }

    public var recordKey: String { title.rawValue }
}

/// Whether a device should have a game installed. Kept per device, so deleting a game on one
/// device is never undone by another, and one device can ask another to install.
public struct InstallIntent: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.install-intent", version: 1, category: .record(.latestPerKey, .own))

    public var device: DeviceID
    public var title: TitleID
    public var wanted: Bool
    public var at: Date

    public init(device: DeviceID, title: TitleID, wanted: Bool, at: Date) {
        self.device = device
        self.title = title
        self.wanted = wanted
        self.at = at
    }

    public var recordKey: String { "\(device.rawValue)/\(title.rawValue)" }
}

/// One settled session, an element of a grow-only set keyed by session: each session is
/// settled once and never changes. Play time is merged on read, with time played on two
/// devices at once counted once.
public struct PlayRecord: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.play-record", version: 1, category: .record(.growOnlySet, .own))

    public var session: SessionID
    public var title: TitleID
    public var device: DeviceID
    public var gameBuild: GameBuildID
    public var started: Date
    public var playable: Date?
    public var ended: Date
    public var outcome: SessionOutcome
    /// The last save committed in the session, so another device can tell whether the cloud has caught up.
    public var lastSave: SaveCommit?

    public init(session: SessionID, title: TitleID, device: DeviceID, gameBuild: GameBuildID, started: Date, playable: Date?, ended: Date, outcome: SessionOutcome, lastSave: SaveCommit? = nil) {
        self.session = session
        self.title = title
        self.device = device
        self.gameBuild = gameBuild
        self.started = started
        self.playable = playable
        self.ended = ended
        self.outcome = outcome
        self.lastSave = lastSave
    }

    public var recordKey: String { session.rawValue }

    /// Time from the first frame to the end; zero for a session that never became playable.
    public var played: Duration {
        guard let playable, ended > playable else { return .zero }
        return .milliseconds(Int64((ended.timeIntervalSince(playable) * 1000).rounded()))
    }
}

/// The synced layers a setting choice can live in; the other layers never leave the device.
public enum SyncedSettingLayer: Codable, Hashable, Sendable {
    case person
    case deviceClass(DeviceClass)

    public var layer: SettingLayer {
        switch self {
        case .person: .person
        case .deviceClass: .deviceClass
        }
    }
}

/// A person-wide or device-class choice for a setting; a nil value clears the layer.
public struct SettingChoice: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.setting-choice", version: 1, category: .record(.latestPerKey, .own))

    public var setting: SettingID
    /// The game the choice is for; nil for the global value.
    public var title: TitleID?
    public var layer: SyncedSettingLayer
    public var value: SettingValue?

    public init(setting: SettingID, title: TitleID? = nil, layer: SyncedSettingLayer, value: SettingValue?) {
        self.setting = setting
        self.title = title
        self.layer = layer
        self.value = value
    }

    public var recordKey: String {
        let layerKey = switch layer {
        case .person: "person"
        case .deviceClass(let deviceClass): deviceClass.rawValue
        }
        return [setting.rawValue, title?.rawValue ?? "*", layerKey].joined(separator: "/")
    }
}

/// A workshop entry the person subscribes to.
public struct WorkshopSubscription: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.workshop-subscription", version: 1, category: .record(.addRemoveSet, .own))

    public var entry: WorkshopEntryID

    public init(entry: WorkshopEntryID) {
        self.entry = entry
    }

    public var recordKey: String { entry.rawValue }
}

public enum ActivityKindTag {}
/// A kind of friend activity; each kind can be turned off for friends on its own.
public typealias ActivityKind = Identifier<ActivityKindTag>

extension Identifier where Tag == ActivityKindTag {
    public static let startedPlaying: ActivityKind = "started-playing"
    public static let finishedGame: ActivityKind = "finished-game"

    /// The setting that turns this kind of activity on or off for friends.
    public var setting: SettingID { SettingID("app.activity.\(rawValue)") }
}

/// Something a person did that friends see on their row, profile and the game's page. Written
/// automatically, never in the moments feed, and kept for a while only.
public struct FriendActivity: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.friend-activity", version: 1, category: .record(.growOnlySet, .ownAndFriends), retention: .days(30))

    public var id: String
    public var kind: ActivityKind
    public var title: TitleID
    public var gameName: String
    public var at: Date
    /// What the kind needs to show.
    public var details: [String: String]

    public init(id: String, kind: ActivityKind, title: TitleID, gameName: String, at: Date, details: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.title = title
        self.gameName = gameName
        self.at = at
        self.details = details
    }

    public var recordKey: String { id }
}
