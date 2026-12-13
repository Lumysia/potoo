import Foundation

struct PlayerProfile: Hashable, Sendable {
    var id: String
    var name: String
    var slot: Int
    var onlinePerson: String?
}

enum PlayerProfiles {
    static let defaultID = "default"
    static let maxSlot = 8

    static func read(_ preferences: DevicePreferences, kind: DeviceKind) -> [PlayerProfile] {
        let stored = kind.isMac ? preferences.app["players.list"] : preferences.shell["players.list"]
        let items = stored?.decodedJSON?.array ?? []
        let online = preferences.app["profiles.online"]?.decodedJSON?.dictionary ?? [:]
        var profiles: [PlayerProfile] = []
        for item in items {
            guard let fields = item.dictionary, let id = fields["id"]?.string else { continue }
            let slot = id == defaultID ? 1 : Int(fields["slot"]?.number ?? 2)
            guard (1...maxSlot).contains(slot) else { continue }
            profiles.append(PlayerProfile(id: id, name: fields["name"]?.string ?? "", slot: slot, onlinePerson: onlinePerson(online[id])))
        }
        if !profiles.contains(where: { $0.id == defaultID }) {
            profiles.insert(PlayerProfile(id: defaultID, name: "", slot: 1, onlinePerson: onlinePerson(online[defaultID])), at: 0)
        }
        return profiles.sorted { $0.slot < $1.slot }
    }

    private static func onlinePerson(_ record: PlistValue?) -> String? {
        guard let fields = record?.dictionary, fields["mode"]?.string == "online" else { return nil }
        return fields["person"]?.string
    }

    static func cloudStem(person: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in person.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return "p_" + String(format: "%016llx", hash == 0 ? 1 : hash)
    }
}

struct PersonResolver: Sendable {
    var manifest: SnapshotManifest

    enum Outcome: Hashable, Sendable {
        case person(String, becauseOf: String)
        case unknown(String)
        case disagrees(person: String, owner: String)
    }

    func resolve(_ profile: PlayerProfile, on device: ManifestDevice) -> Outcome {
        if let mapped = device.profiles[profile.id] { return .person(mapped, becauseOf: "the manifest maps profile \(profile.id)") }
        if let burrow = profile.onlinePerson {
            guard let person = manifest.person(burrowPerson: burrow) else {
                return .unknown("online profile \(profile.id) belongs to Burrow person \(burrow), which no person in the manifest lists under \"burrowPeople\"")
            }
            if profile.slot == 1, let owner = device.owner, owner != person.id { return .disagrees(person: person.id, owner: owner) }
            return .person(person.id, becauseOf: "its online profile names \(person.id)")
        }
        if profile.slot == 1, let owner = device.owner { return .person(owner, becauseOf: "the default player of \(device.id), owned by \(owner)") }
        if let owner = device.owner, profile.id != PlayerProfiles.defaultID {
            return .unknown("profile \(profile.id) on \(device.id) has no online person; the device is owned by \(owner), but that does not say whose profile it is")
        }
        return .unknown("\(device.id) has no owner and profile \(profile.id) is not online")
    }
}
