import Foundation

enum ConsoleUsers {
    static let lowBase: UInt64 = 0x78626c0000000000

    static func deviceUID(_ input: DeviceInput) -> String? {
        guard let text = Files.text(input.files.deviceUIDFile) else { return nil }
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return digits.count == 16 && digits.allSatisfy(\.isHexDigit) ? digits.lowercased() : nil
    }

    static func plan(for person: String, inputs: [DeviceInput], uses: [SlotUse], snapshot: Snapshot) -> ConsoleUserPlan {
        let relevant = inputs.filter { input in input.device.owner == person || uses.contains { $0.device == input.device.id && $0.person == person } }
        let devices = relevant.map { input -> DeviceConsoleID in
            let high = deviceUID(input)
            let players = uses.filter { $0.device == input.device.id && $0.person == person }.map { PlayerConsoleID(slot: $0.slot, profile: $0.profile, low: String(format: "%016llx", lowBase + UInt64($0.slot))) }
            let unique = Dictionary(players.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first }).values.sorted { $0.slot < $1.slot }
            return DeviceConsoleID(device: input.device.id, found: high != nil, high: high, players: unique)
        }
        return ConsoleUserPlan(devices: devices, sharedIDs: sharedIDs(for: person, snapshot: snapshot))
    }

    private static func sharedIDs(for person: String, snapshot: Snapshot) -> [SharedConsoleID] {
        guard let entry = snapshot.manifest.person(person) else { return [] }
        let stems = Set(entry.burrowPeople.map(PlayerProfiles.cloudStem(person:)))
        let cloud = CloudFolders(snapshot: snapshot)
        var found: [SharedConsoleID] = []
        for folder in snapshot.manifest.cloud {
            for title in cloud.titles(in: folder) {
                for stem in cloud.uidStems(in: folder, title: title) where stems.contains(stem) {
                    if let shared = cloud.sharedID(folder, title: title, stem: stem) { found.append(shared) }
                }
            }
        }
        return found
    }
}
