import Foundation

public enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case mac
    case iphone
    case ipad

    public var isMac: Bool { self == .mac }
}

public struct ManifestPerson: Codable, Hashable, Sendable {
    public var id: String
    public var name: String?
    public var burrowPeople: [String]
    public var timeZone: String?

    public init(id: String, name: String? = nil, burrowPeople: [String] = [], timeZone: String? = nil) {
        self.id = id
        self.name = name
        self.burrowPeople = burrowPeople
        self.timeZone = timeZone
    }

    private enum CodingKeys: String, CodingKey { case id, name, burrowPeople, timeZone }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        burrowPeople = try container.decodeIfPresent([String].self, forKey: .burrowPeople) ?? []
        timeZone = try container.decodeIfPresent(String.self, forKey: .timeZone)
    }

    public var label: String { name ?? id }
}

public struct ManifestDevice: Codable, Hashable, Sendable {
    public var id: String
    public var kind: DeviceKind
    public var name: String?
    public var owner: String?
    public var home: String?
    public var profiles: [String: String]

    public init(id: String, kind: DeviceKind, name: String? = nil, owner: String? = nil, home: String? = nil, profiles: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.name = name
        self.owner = owner
        self.home = home
        self.profiles = profiles
    }

    private enum CodingKeys: String, CodingKey { case id, kind, name, owner, home, profiles }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(DeviceKind.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        owner = try container.decodeIfPresent(String.self, forKey: .owner)
        home = try container.decodeIfPresent(String.self, forKey: .home)
        profiles = try container.decodeIfPresent([String: String].self, forKey: .profiles) ?? [:]
    }

    public var label: String { name ?? id }
}

public struct ManifestCloud: Codable, Hashable, Sendable {
    public var id: String
    public var owner: String?

    public init(id: String, owner: String? = nil) {
        self.id = id
        self.owner = owner
    }
}

public struct SnapshotManifest: Codable, Hashable, Sendable {
    public static let currentFormat = 1

    public var format: Int
    public var timeZone: String?
    public var people: [ManifestPerson]
    public var devices: [ManifestDevice]
    public var cloud: [ManifestCloud]

    public init(format: Int = SnapshotManifest.currentFormat, timeZone: String? = nil, people: [ManifestPerson], devices: [ManifestDevice], cloud: [ManifestCloud] = []) {
        self.format = format
        self.timeZone = timeZone
        self.people = people
        self.devices = devices
        self.cloud = cloud
    }

    private enum CodingKeys: String, CodingKey { case format, timeZone, people, devices, cloud }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(Int.self, forKey: .format)
        timeZone = try container.decodeIfPresent(String.self, forKey: .timeZone)
        people = try container.decode([ManifestPerson].self, forKey: .people)
        devices = try container.decode([ManifestDevice].self, forKey: .devices)
        cloud = try container.decodeIfPresent([ManifestCloud].self, forKey: .cloud) ?? []
    }

    public func person(_ id: String) -> ManifestPerson? { people.first { $0.id == id } }

    public func device(_ id: String) -> ManifestDevice? { devices.first { $0.id == id } }

    public func person(burrowPerson: String) -> ManifestPerson? { people.first { $0.burrowPeople.contains(burrowPerson) } }

    public func validate() throws {
        guard format == Self.currentFormat else { throw ConvertError.badManifest("format \(format) is not \(Self.currentFormat)") }
        try requireUnique(people.map(\.id), "person")
        try requireUnique(devices.map(\.id), "device")
        try requireUnique(cloud.map(\.id), "cloud folder")
        for device in devices {
            if let owner = device.owner, person(owner) == nil { throw ConvertError.badManifest("device \(device.id) is owned by unknown person \(owner)") }
            if device.kind.isMac, device.home?.hasPrefix("/") != true { throw ConvertError.badManifest("Mac \(device.id) needs \"home\", the absolute path of its home folder") }
            for target in device.profiles.values where person(target) == nil { throw ConvertError.badManifest("device \(device.id) maps a profile to unknown person \(target)") }
        }
        for folder in cloud {
            if let owner = folder.owner, person(owner) == nil { throw ConvertError.badManifest("cloud folder \(folder.id) is owned by unknown person \(owner)") }
        }
        for zone in [timeZone].compactMap({ $0 }) + people.compactMap(\.timeZone) where TimeZone(identifier: zone) == nil {
            throw ConvertError.badManifest("unknown time zone \(zone)")
        }
    }

    private func requireUnique(_ ids: [String], _ what: String) throws {
        var seen = Set<String>()
        for id in ids {
            if id.isEmpty || id.contains("/") { throw ConvertError.badManifest("\(what) id \"\(id)\" is not a plain name") }
            if !seen.insert(id).inserted { throw ConvertError.badManifest("\(what) id \(id) appears twice") }
        }
    }
}

public enum ConvertError: Error, CustomStringConvertible, Equatable {
    case badManifest(String)
    case unreadable(path: String, reason: String)
    case missingSnapshot(String)

    public var description: String {
        switch self {
        case .badManifest(let reason): "manifest.json: \(reason)"
        case .unreadable(let path, let reason): "\(path): \(reason)"
        case .missingSnapshot(let path): "\(path) is not a snapshot folder (no manifest.json)"
        }
    }
}
