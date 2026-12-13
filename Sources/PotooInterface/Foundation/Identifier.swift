import Foundation

/// A stable, opaque identifier whose `Tag` keeps ids of different things apart at compile time.
///
/// Every id in Potoo is a string on the wire: titles, people, devices, sessions, rooms, build
/// requests, settings, digests. The tag is a phantom type; it costs nothing at runtime.
public struct Identifier<Tag>: RawRepresentable, Hashable, Comparable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    /// A new random id, for things this device creates (sessions, requests, rooms).
    public static func random() -> Self {
        Self(UUID().uuidString.lowercased())
    }

    public var description: String { rawValue }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Identifier: Codable {
    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension Identifier: CodingKeyRepresentable {
    public var codingKey: any CodingKey { AnyCodingKey(rawValue) }

    public init?<T: CodingKey>(codingKey: T) {
        self.init(codingKey.stringValue)
    }
}

struct AnyCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ stringValue: String) { self.stringValue = stringValue }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

public enum TitleTag {}
public enum GameBuildTag {}
public enum PersonTag {}
public enum DeviceTag {}
public enum SessionTag {}
public enum RoomTag {}
public enum BuildRequestTag {}
public enum BuildJobTag {}
public enum EngineTag {}
public enum DigestTag {}
public enum SettingTag {}
public enum WorkshopEntryTag {}
public enum WorkshopKindTag {}
public enum AchievementTag {}
public enum MediaTag {}
public enum CaptureTag {}

/// A game, as the engine names it (for nxnative, the 16-digit title id).
public typealias TitleID = Identifier<TitleTag>
/// One build of a game's code, as the engine names it (for nxnative, the main module's build id).
/// Achievement rules and cheats are chosen by it.
public typealias GameBuildID = Identifier<GameBuildTag>
/// A person in Burrow, in Burrow's string form. Build hosts are people too.
public typealias PersonID = Identifier<PersonTag>
/// A device in Burrow, in Burrow's string form.
public typealias DeviceID = Identifier<DeviceTag>
/// One play session, from launch to settlement.
public typealias SessionID = Identifier<SessionTag>
/// A room, the same id as its Burrow room.
public typealias RoomID = Identifier<RoomTag>
/// A device's request for a build; fixed once sent.
public typealias BuildRequestID = Identifier<BuildRequestTag>
/// A job on a build host; several requests for the same manifest share one job.
public typealias BuildJobID = Identifier<BuildJobTag>
/// An engine, such as `nxnative`.
public typealias EngineID = Identifier<EngineTag>
/// A content digest in `algorithm:hex` form, such as `sha256:…`.
public typealias Digest = Identifier<DigestTag>
/// A setting, prefixed by who registered it: `engine.nxnative.…`, `app.saves.…`, `mod.<entry>.…`.
public typealias SettingID = Identifier<SettingTag>
/// A workshop entry; stays the same across its versions.
public typealias WorkshopEntryID = Identifier<WorkshopEntryTag>
/// A kind of workshop content, such as `resource-mod`.
public typealias WorkshopKindID = Identifier<WorkshopKindTag>
/// An achievement within one game's rules.
public typealias AchievementID = Identifier<AchievementTag>
/// A screenshot or recording.
public typealias MediaID = Identifier<MediaTag>
/// A host's request that a device run a capture session.
public typealias CaptureID = Identifier<CaptureTag>
