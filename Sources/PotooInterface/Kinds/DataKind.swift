import Foundation

/// How a Burrow personal record merges across a person's devices. Burrow offers a fixed set
/// so every device computes the same result whatever app version it runs.
public enum MergeRule: String, Hashable, Sendable {
    case latestPerKey
    case addRemoveSet
    case growOnlySet
    case perDevice
    case maximum
}

/// Who reads a personal record or a status.
public enum Readers: String, Hashable, Sendable {
    case own
    case ownAndFriends
}

/// How long Burrow keeps a kind's entries.
public enum Retention: Hashable, Sendable {
    case forever
    case days(Int)
}

/// Who a message is written for.
public enum MessageReader: String, Hashable, Sendable {
    /// A person, who reads it in a chat, where its card draws it.
    case person
    /// The app itself, such as a build host's answers: it is in no chat, count or notification.
    case app
}

/// Which Burrow category carries a kind, with its category's parameters.
public enum DataCategory: Hashable, Sendable {
    /// A personal record under a key, merged by a fixed rule.
    case record(MergeRule, Readers)
    /// A persistent message to a person or group, chosen per send; the author may edit it.
    case message(MessageReader)
    /// Short-lived state, one value per device, gone after `expiry` without a refresh.
    case status(Readers, expiry: Duration)
}

/// How the app registers one of its data kinds with Burrow. The app's startup registers every
/// descriptor in `DataKinds.registry`; Burrow stores and delivers the bytes without reading them.
public struct DataKindDescriptor: Hashable, Sendable {
    public var name: String
    /// The format version this app writes; it reads every version up to this one. Burrow
    /// carries it with messages; records and statuses carry none, so their payloads only ever
    /// gain optional fields, and a value an older app can't read is skipped.
    public var version: UInt32
    public var category: DataCategory
    public var maximumBytes: Int
    public var retention: Retention

    /// The largest `maximumBytes` Burrow registers (its `Limits.kindBytes`): one value has to fit
    /// one signed entry. Anything bigger travels as a Burrow file the message points to.
    public static let largestBytes = 120 * 1024

    public init(name: String, version: UInt32, category: DataCategory, maximumBytes: Int = 64 * 1024, retention: Retention = .forever) {
        self.name = name
        self.version = version
        self.category = category
        self.maximumBytes = maximumBytes
        self.retention = retention
    }
}

/// A payload the app sends or syncs through Burrow, encoded with `Wire`.
public protocol DataKind: Codable, Hashable, Sendable {
    static var descriptor: DataKindDescriptor { get }
}

/// A data kind stored as a personal record under a key.
public protocol RecordKind: DataKind {
    /// The record's key: the element for sets, the slot that the latest value fills otherwise.
    var recordKey: String { get }
}

extension DataKind {
    public func encoded() throws(Reason) -> Data {
        let data = try Wire.encode(self)
        guard data.count <= Self.descriptor.maximumBytes else {
            throw Reason.tooLarge.with(["kind": Self.descriptor.name, "bytes": String(data.count)])
        }
        return data
    }

    /// Decodes bytes written in `version` of this kind; newer versions need a newer app.
    public static func decoded(from data: Data, version: UInt32) throws(Reason) -> Self {
        guard version <= descriptor.version else { throw .needsNewerApp }
        return try Wire.decode(Self.self, from: data)
    }
}

/// A registered data kind: its descriptor and how to read its bytes without knowing its type.
public struct DataKindEntry: Registrable {
    public let descriptor: DataKindDescriptor
    private let decoder: @Sendable (Data, UInt32) throws(Reason) -> any DataKind

    public init<Kind: DataKind>(_ kind: Kind.Type) {
        descriptor = Kind.descriptor
        decoder = { (data, version) throws(Reason) in try Kind.decoded(from: data, version: version) }
    }

    public var key: String { descriptor.name }

    public func decode(_ data: Data, version: UInt32) throws(Reason) -> any DataKind {
        try decoder(data, version)
    }
}

extension Registry where Entry == DataKindEntry {
    /// Reads any registered kind's bytes; an unknown kind or a newer version needs a newer app,
    /// which a card shows instead of the content.
    public func decode(kind name: String, version: UInt32, data: Data) throws(Reason) -> any DataKind {
        guard let entry = self[name] else { throw .needsNewerApp }
        return try entry.decode(data, version: version)
    }
}
