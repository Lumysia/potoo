import Foundation

/// What an identifier names, the one way it is written, and which strings from outside this device
/// can be one.
public protocol IdentifierTag {
    static func canonical(_ rawValue: String) -> String
    static func accepts(_ rawValue: String) -> Bool
}

extension IdentifierTag {
    public static func canonical(_ rawValue: String) -> String { rawValue }
    public static func accepts(_ rawValue: String) -> Bool { true }
}

/// A stable, opaque identifier whose `Tag` keeps ids of different things apart at compile time.
///
/// Every id in Potoo is a string on the wire: titles, people, devices, sessions, rooms, build
/// requests, settings, digests. The tag is a phantom type; it costs nothing at runtime.
public struct Identifier<Tag: IdentifierTag>: RawRepresentable, Hashable, Comparable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = Tag.canonical(rawValue)
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public init(stringLiteral value: String) {
        self.init(rawValue: value)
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
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
        guard Tag.accepts(rawValue) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an identifier of this kind")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension Identifier: CodingKeyRepresentable {
    public var codingKey: any CodingKey { AnyCodingKey(rawValue) }

    public init?<T: CodingKey>(codingKey: T) {
        guard Tag.accepts(codingKey.stringValue) else { return nil }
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

/// A title names folders and files wherever a game keeps something, and titles arrive from other
/// people, so one is only letters, digits and hyphens and can never lead to another folder. Sources
/// differ in the case of its digits; capitals make them one title.
public enum TitleTag: IdentifierTag {
    public static func canonical(_ rawValue: String) -> String { rawValue.uppercased() }

    public static func accepts(_ rawValue: String) -> Bool {
        !rawValue.isEmpty && rawValue.allSatisfy { $0 == "-" || $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
/// Engines and mods write a build's digits in either case; small letters make them one build.
public enum GameBuildTag: IdentifierTag {
    public static func canonical(_ rawValue: String) -> String { rawValue.lowercased() }
}
public enum PersonTag: IdentifierTag {}
public enum DeviceTag: IdentifierTag {}
public enum SessionTag: IdentifierTag {}
public enum RoomTag: IdentifierTag {}
public enum BuildRequestTag: IdentifierTag {}
public enum BuildJobTag: IdentifierTag {}
public enum EngineTag: IdentifierTag {}
public enum DigestTag: IdentifierTag {}
public enum SettingTag: IdentifierTag {}
public enum WorkshopEntryTag: IdentifierTag {}
public enum WorkshopKindTag: IdentifierTag {}
public enum GamePlatformTag: IdentifierTag {}

/// A game, spelled as its platform spells it (`GamePlatform`).
public typealias TitleID = Identifier<TitleTag>
/// One build of a game's code, as the engine names it (for nxnative, the main module's build id).
/// Cheats are chosen by it.
public typealias GameBuildID = Identifier<GameBuildTag>
/// A person in Burrow, in Burrow's string form. Build hosts are people too.
public typealias PersonRef = Identifier<PersonTag>
/// A device: in rooms its Burrow id in string form, in play records and everything else kept per
/// device the id Potoo made for it (`DeviceInfo.id`).
public typealias DeviceRef = Identifier<DeviceTag>
/// One play session, from launch to settlement.
public typealias SessionID = Identifier<SessionTag>
/// A room, the same id as its Burrow room.
public typealias RoomRef = Identifier<RoomTag>
/// A device's request for a build; fixed once sent.
public typealias BuildRequestID = Identifier<BuildRequestTag>
/// A job on a build host; several requests for the same manifest share one job.
public typealias BuildJobID = Identifier<BuildJobTag>
/// What a game is made for, such as `switch`.
public typealias GamePlatformID = Identifier<GamePlatformTag>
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
