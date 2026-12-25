import Foundation

/// The operating system a build targets.
public enum Platform: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case iOS
    case macOS
}

/// A kind of device; some settings and layouts differ per class.
public enum DeviceClass: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case iPhone
    case iPad
    case mac

    public var platform: Platform {
        switch self {
        case .iPhone, .iPad: .iOS
        case .mac: .macOS
        }
    }
}

/// An operating system version such as 26.0.
public struct OSVersion: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int

    public init(_ major: Int, _ minor: Int = 0) {
        self.major = major
        self.minor = minor
    }

    public var description: String { "\(major).\(minor)" }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor) < (rhs.major, rhs.minor)
    }
}

/// What a build is made for: a platform and the lowest OS it runs on.
public struct BuildTarget: Codable, Hashable, Sendable {
    public var platform: Platform
    public var minimumOS: OSVersion

    public init(platform: Platform, minimumOS: OSVersion) {
        self.platform = platform
        self.minimumOS = minimumOS
    }
}

/// Something engines may need that some devices don't have.
public enum DeviceFeature: String, Codable, Sendable {
    /// Apps may run code they make while they run.
    case jit
    /// The GPU reads BC-compressed textures.
    case bcTextures
}

/// This device as builds and settings see it.
public struct DeviceInfo: Codable, Hashable, Sendable {
    public var id: DeviceRef
    public var deviceClass: DeviceClass
    public var os: OSVersion
    /// The GPU architecture as Metal reports it (`MTLDevice.architecture.name`, such as
    /// `applegpu_g17p`); pipeline archives are made per architecture, which a GPU family can't pick.
    public var gpuArchitecture: String
    /// What the device found it can't do; nil when it didn't look.
    public var lacks: Set<DeviceFeature>?

    public init(id: DeviceRef, deviceClass: DeviceClass, os: OSVersion, gpuArchitecture: String, lacks: Set<DeviceFeature>? = nil) {
        self.id = id
        self.deviceClass = deviceClass
        self.os = os
        self.gpuArchitecture = gpuArchitecture
        self.lacks = lacks
    }

    public var target: BuildTarget {
        BuildTarget(platform: deviceClass.platform, minimumOS: os)
    }
}

/// A value with per-key exceptions, such as a default that differs on iPhone.
public struct Varying<Key: Hashable & Sendable & Codable & CodingKeyRepresentable, Value: Hashable & Sendable & Codable>: Hashable, Sendable, Codable {
    public var base: Value
    public var exceptions: [Key: Value]

    public init(_ base: Value, exceptions: [Key: Value] = [:]) {
        self.base = base
        self.exceptions = exceptions
    }

    public subscript(key: Key) -> Value {
        exceptions[key] ?? base
    }
}

/// Amount done out of a total that may not be known yet; no percentage without a total.
public struct WorkProgress: Codable, Hashable, Sendable {
    public var done: Int64
    public var total: Int64?

    public init(done: Int64, total: Int64?) {
        self.done = done
        self.total = total
    }

    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return Double(done) / Double(total)
    }
}

/// One of the engine's local user slots, 1 to 8, as a console's users.
public struct UserSlot: RawRepresentable, CaseIterable, Codable, Hashable, Comparable, Sendable {
    public static let allCases = (1...8).compactMap(UserSlot.init(rawValue:))

    public let rawValue: Int

    public init?(rawValue: Int) {
        guard (1...8).contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public static let primary = UserSlot(rawValue: 1)!

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(Int.self)
        guard let slot = UserSlot(rawValue: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "user slot \(value)"))
        }
        self = slot
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}
