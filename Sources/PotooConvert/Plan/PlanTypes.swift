import Foundation
import PotooInterface

public struct ConversionPlan: Codable, Hashable, Sendable {
    public static let currentFormat = 1

    public var format: Int
    public var devices: [DevicePlan]
    public var people: [PersonPlan]
    public var unassigned: UnassignedPlan
    public var questions: [PlanQuestion]
    public var notes: [PlanNote]
    public var hashCheck: HashCheck
}

public struct HashCheck: Codable, Hashable, Sendable {
    public var slotsWithBaseline: Int
    public var hashEqualsBaseline: Int
}

public struct DevicePlan: Codable, Hashable, Sendable {
    public var id: String
    public var kind: DeviceKind
    public var owner: String?
    public var titlesWithSaves: [String]
    public var playHistoryFound: Bool
    public var libraryFound: Bool
    public var launcherListsFound: Int
}

public struct PersonPlan: Codable, Hashable, Sendable {
    public var person: String
    public var name: String
    public var saves: [SavePlan]
    public var consoleUsers: ConsoleUserPlan
    public var play: PlayPlan
    public var settings: SettingsPlan
    public var library: [LibraryTitlePlan]
}

public struct UnassignedPlan: Codable, Hashable, Sendable {
    public var saves: [SavePlan]
    public var play: [UnassignedPlay]
    public var settings: SettingsPlan
}

public struct UnassignedPlay: Codable, Hashable, Sendable {
    public var device: String
    public var titles: [String]
    public var seconds: Double
}

public struct PlanNote: Codable, Hashable, Sendable {
    public var path: String
    public var message: String
}

public struct PlanQuestion: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case twoCandidateSaves
        case bothChanged
        case cloudMissing
        case cloudUnreadable
        case cloudCopiesDiffer
        case saveLocationsDiffer
        case profileNotTiedToPerson
        case profileDisagreesWithDevice
        case slotReused
        case slotWithoutProfile
        case cloudFileWithoutOwner
        case cloudFileWithoutPlayer
        case cleanCannotTell
        case noLauncherList
        case playTimeWithoutDays
        case dayLongerThan24Hours
        case deviceWithoutOwner
        case otherEngineSave
        case baselineDisagrees
    }

    public var kind: Kind
    public var person: String?
    public var device: String?
    public var title: String?
    public var summary: String
    public var details: [String]
}

public struct SavePlan: Codable, Hashable, Sendable {
    public var title: String
    public var gameName: String?
    public var person: String?
    public var player: PlayerRef
    public var chosen: SaveCopy?
    public var alternatives: [SaveAlternative]
    public var backups: [KeptBackup]
    public var clean: CleanVerdict
    public var reasons: [String]
}

public struct PlayerRef: Codable, Hashable, Sendable {
    public var device: String
    public var profile: String?
    public var profileName: String?
    public var slot: Int
    public var nickname: String?
}

public struct SaveCopy: Codable, Hashable, Sendable {
    public enum Origin: String, Codable, Hashable, Sendable { case device, cloud }

    public var origin: Origin
    public var source: String
    public var slot: Int
    public var fingerprint: SaveFingerprint
    public var folders: [String]
    public var cloudFile: String?
    public var siblings: [SaveSibling]
    public var verdict: SaveVerdict?
}

public struct SaveSibling: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case deviceSave, sizeRecord, usersRegistry }

    public var kind: Kind
    public var path: String
}

public struct SaveAlternative: Codable, Hashable, Sendable {
    public var copy: SaveCopy
    public var reason: String
}

public struct KeptBackup: Codable, Hashable, Sendable {
    public var device: String
    public var slot: Int
    public var path: String
    public var side: String
    public var hasDeviceSave: Bool
}

public struct CleanVerdict: Codable, Hashable, Sendable {
    public enum Status: String, Codable, Hashable, Sendable { case clean, notClean, cannotTell }

    public var status: Status
    public var reasons: [String]

    public static let clean = CleanVerdict(status: .clean, reasons: [])
}

public struct ConsoleUserPlan: Codable, Hashable, Sendable {
    public var devices: [DeviceConsoleID]
    public var sharedIDs: [SharedConsoleID]
}

public struct DeviceConsoleID: Codable, Hashable, Sendable {
    public var device: String
    public var found: Bool
    public var high: String?
    public var players: [PlayerConsoleID]
}

public struct PlayerConsoleID: Codable, Hashable, Sendable {
    public var slot: Int
    public var profile: String?
    public var low: String
}

public struct SharedConsoleID: Codable, Hashable, Sendable {
    public var title: String
    public var cloud: String
    public var stem: String
    public var high: String
    public var low: String
}

public struct PlayPlan: Codable, Hashable, Sendable {
    public var timeZone: String
    public var sessions: [PlannedPlaySession]
    public var totals: [PlayTotal]
}

public struct PlayTotal: Codable, Hashable, Sendable {
    public var title: String
    public var device: String
    public var seconds: Double
    public var days: Int
    public var undatedSeconds: Double
}

public struct PlannedPlaySession: Codable, Hashable, Sendable {
    public var session: SessionID
    public var title: TitleID
    public var oldDevice: String
    public var day: String
    public var started: Date
    public var ended: Date

    public func record(device: DeviceID, gameBuild: GameBuildID) -> PlayRecord {
        PlayRecord(session: session, title: title, device: device, gameBuild: gameBuild, started: started, playable: started, ended: ended, outcome: .exited)
    }
}
