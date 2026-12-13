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

    public init(title: TitleID, name: String, host: PersonID, added: Date, removed: Bool = false) {
        self.title = title
        self.name = name
        self.host = host
        self.added = added
        self.removed = removed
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

/// One settled session. Each device writes its own; play time is merged on read, with time
/// played on two devices at once counted once.
public struct PlayRecord: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.play-record", version: 1, category: .record(.perDevice, .own))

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

/// A person-wide or device-class choice for a setting; a nil value clears the layer.
public struct SettingChoice: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.setting-choice", version: 1, category: .record(.latestPerKey, .own))

    public var setting: SettingID
    /// The game the choice is for; nil for the global value.
    public var title: TitleID?
    /// `.person` or `.deviceClass`; the other layers never sync.
    public var layer: SettingLayer
    public var deviceClass: DeviceClass?
    public var value: SettingValue?

    public init(setting: SettingID, title: TitleID? = nil, layer: SettingLayer, deviceClass: DeviceClass? = nil, value: SettingValue?) {
        self.setting = setting
        self.title = title
        self.layer = layer
        self.deviceClass = deviceClass
        self.value = value
    }

    public var recordKey: String {
        [setting.rawValue, title?.rawValue ?? "*", String(layer.rawValue), deviceClass?.rawValue ?? "*"].joined(separator: "/")
    }
}

/// An unlocked achievement; never taken back, so recomputing can't unlock twice.
public struct AchievementUnlock: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.achievement-unlock", version: 1, category: .record(.growOnlySet, .own))

    public var title: TitleID
    public var achievement: AchievementID
    public var unlocked: Date
    public var gameBuild: GameBuildID

    public init(title: TitleID, achievement: AchievementID, unlocked: Date, gameBuild: GameBuildID) {
        self.title = title
        self.achievement = achievement
        self.unlocked = unlocked
        self.gameBuild = gameBuild
    }

    public var recordKey: String { "\(title.rawValue)/\(achievement.rawValue)" }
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
