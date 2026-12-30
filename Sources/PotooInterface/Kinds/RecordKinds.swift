import Foundation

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

/// A friend the person keeps at the top of their friends list, on each of their devices.
public struct FavoriteFriend: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.favorite-friend", version: 1, category: .record(.addRemoveSet, .own))

    public var person: PersonRef

    public init(person: PersonRef) {
        self.person = person
    }

    public var recordKey: String { person.rawValue }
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

/// Whether a device should have a game installed. Kept per device, so deleting a game on one
/// device is never undone by another, and one device can ask another to install.
public struct InstallIntent: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.install-intent", version: 1, category: .record(.latestPerKey, .own))

    public var device: DeviceRef
    public var title: TitleID
    public var wanted: Bool
    public var at: Date

    public init(device: DeviceRef, title: TitleID, wanted: Bool, at: Date) {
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
    public var device: DeviceRef
    public var gameBuild: GameBuildID
    public var started: Date
    public var playable: Date?
    public var ended: Date
    public var outcome: SessionOutcome
    /// The last save the player or the device committed in the session, so another device can tell
    /// whether the cloud has caught up.
    public var lastSave: SaveCommit?
    public var playedWith: Set<PersonRef>?

    public init(session: SessionID, title: TitleID, device: DeviceRef, gameBuild: GameBuildID, started: Date, playable: Date?, ended: Date, outcome: SessionOutcome, lastSave: SaveCommit? = nil, playedWith: Set<PersonRef>? = nil) {
        self.session = session
        self.title = title
        self.device = device
        self.gameBuild = gameBuild
        self.started = started
        self.playable = playable
        self.ended = ended
        self.outcome = outcome
        self.lastSave = lastSave
        self.playedWith = playedWith
    }

    public var recordKey: String { session.rawValue }

    /// Time from the first frame to the end; zero for a session that never became playable.
    public var played: Duration {
        guard let playable, ended > playable else { return .zero }
        return .milliseconds(Int64((ended.timeIntervalSince(playable) * 1000).rounded()))
    }
}

extension Sequence where Element == PlayRecord {
    /// The newest save of `kind` these sessions, newest first, are known to have made. A game that
    /// keeps one kind of save names it whatever the session called it: a device's save was once
    /// committed as the first player's.
    public func newestSave(_ kind: SaveKind, ofGameKeeping kinds: Set<SaveKind>) -> Digest? {
        first { record in record.lastSave.map { $0.part.kind == kind || kinds == [kind] } ?? false }?.lastSave?.digest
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

/// One of the person's records in a game's own online services (a score, a board entry, a
/// stored document), as the room server keeps it (`KeptRecord`). Friends read it, so whoever
/// hosts the next room has everyone's.
public struct GameRecord: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.game-record", version: 1, category: .record(.latestPerKey, .ownAndFriends), maximumBytes: DataKindDescriptor.largestBytes)

    public var title: TitleID
    public var account: String
    public var key: String
    public var value: Data
    /// When and in which session the player's device stored it, which nothing can tell later:
    /// the session leads to the save and the build it was played with.
    public var made: Date?
    public var session: SessionID?
    /// The first value this record had, nil while it still has it: games send every board a save
    /// holds when they first go online, so only a later value was surely played for.
    public var first: Data?
    /// When `first` was stored.
    public var begun: Date?

    public init(title: TitleID, account: String, key: String, value: Data, made: Date? = nil, session: SessionID? = nil, first: Data? = nil, begun: Date? = nil) {
        self.title = title
        self.account = account
        self.key = key
        self.value = value
        self.made = made
        self.session = session
        self.first = first
        self.begun = begun
    }

    public var recordKey: String { Self.recordKey(title: title, account: account, key: key) }

    public static func recordKey(title: TitleID, account: String, key: String) -> String {
        "\(title.rawValue)/\(account)/\(key)"
    }

    public var kept: KeptRecord { KeptRecord(account: account, key: key, value: value) }
}

/// What a person called one of a game's boards and how they read its scores, which the games
/// themselves never say. It is theirs alone: no friend gets it.
public struct BoardLabel: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.board-label.own", version: 1, category: .record(.latestPerKey, .own))

    public var title: TitleID
    public var board: String
    /// What the game calls it, kept for a board that has no scores left to say so.
    public var gameName: String?
    public var name: String?
    /// Which end wins, where the game doesn't say.
    public var order: ScoreOrder?
    public var unit: ScoreUnit?
    public var made: Date

    public init(title: TitleID, board: String, gameName: String? = nil, name: String?, order: ScoreOrder? = nil, unit: ScoreUnit? = nil, made: Date = Date()) {
        self.title = title
        self.board = board
        self.gameName = gameName
        self.name = name
        self.order = order
        self.unit = unit
        self.made = made
    }

    public var recordKey: String { Self.recordKey(title: title, board: board) }

    public static func recordKey(title: TitleID, board: String) -> String {
        "\(title.rawValue)/\(board)"
    }
}

/// A record its person doesn't share: the same one, under a kind only their own devices read.
/// Burrow fixes a kind's readers, so sharing is moving a record between the two.
public struct Unshared<Record: RecordKind>: RecordKind {
    public static var descriptor: DataKindDescriptor {
        let shared = Record.descriptor
        guard case .record(let rule, _) = shared.category else { preconditionFailure("\(shared.name) is not a record kind") }
        return DataKindDescriptor(name: "\(shared.name).own", version: shared.version, category: .record(rule, .own), maximumBytes: shared.maximumBytes)
    }

    public var record: Record

    public init(_ record: Record) {
        self.record = record
    }

    public var recordKey: String { record.recordKey }

    public init(from decoder: any Decoder) throws {
        record = try Record(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try record.encode(to: encoder)
    }
}

public enum ActivityKindTag: IdentifierTag {}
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

/// What one of the person's devices says about itself to the others, so the devices list can
/// tell them apart: which kind of device it is, its system and when it first joined. Each device
/// writes its own; the name and ring colour stay Burrow's device label.
public struct DeviceDetails: RecordKind {
    public static let descriptor = DataKindDescriptor(name: "potoo.device-details", version: 1, category: .record(.perDevice, .own))

    public var deviceClass: DeviceClass
    public var os: OSVersion
    public var linked: Date
    /// The id the device's play records carry (`PlayRecord.device`), so another device can tell
    /// whose they are; nil until the device has opened a version that says it.
    public var recordsAs: DeviceRef?
    /// Whether it rings the person's other devices while they are closed.
    public var ringsOthers: Bool?
    /// Its app keeps a post from the friends it wasn't meant for (`PostReach`).
    public var limitsPosts: Bool?

    public init(deviceClass: DeviceClass, os: OSVersion, linked: Date, recordsAs: DeviceRef? = nil, ringsOthers: Bool? = nil, limitsPosts: Bool? = nil) {
        self.deviceClass = deviceClass
        self.os = os
        self.linked = linked
        self.recordsAs = recordsAs
        self.ringsOthers = ringsOthers
        self.limitsPosts = limitsPosts
    }

    public var recordKey: String { "" }
}
