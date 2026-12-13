import Foundation

public struct SettingsPlan: Codable, Hashable, Sendable {
    public var appWide: [SettingChoicePlan]
    public var perGame: [GameSettingsPlan]
    public var dropped: [DroppedSetting]

    public static let empty = SettingsPlan(appWide: [], perGame: [], dropped: [])
}

public struct GameSettingsPlan: Codable, Hashable, Sendable {
    public var title: String
    public var choices: [SettingChoicePlan]
}

public struct SettingChoicePlan: Codable, Hashable, Sendable {
    public var key: String
    public var value: PlistValue
    public var buildDefault: PlistValue?
    public var device: String
    public var source: String
    public var label: String?
    public var section: String?
}

public enum DropReason: String, Codable, Hashable, Sendable {
    case isOldDefault
    case notOfferedByBuild
    case valueNotOffered
    case parentSettingOff
    case diagnostic
    case workaround
    case devicePath
    case testOnly
    case notInCatalogue
    case oldAppMachinery
    case oldAppState
    case handledElsewhere
    case hardwareSpecific
}

public struct DroppedSetting: Codable, Hashable, Sendable {
    public var key: String
    public var value: String
    public var device: String
    public var title: String?
    public var reason: DropReason
}

public struct LibraryTitlePlan: Codable, Hashable, Sendable {
    public var title: String
    public var name: String
    public var customName: String?
    public var artwork: [ArtworkPlan]
    public var mods: [String]
    public var sourcePackages: [String: [String]]
    public var lastPlayed: Date?
    public var seenOn: [String]
}

public struct ArtworkPlan: Codable, Hashable, Sendable {
    public var slot: String
    public var device: String
    public var file: String
    public var present: Bool
    public var focusX: Double
    public var focusY: Double
}
