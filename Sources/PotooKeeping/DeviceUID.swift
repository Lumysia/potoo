import Crypto
import Foundation
import PotooInterface

/// Games keep these ids in their saves, so a player needs the same one on every device and in any
/// slot.
package enum DeviceUID {
    private static let fileName = "device-uid"
    private static let firstUser: UInt64 = 0x7862_6c00_0000_0001

    package static func users(of plan: SessionPlan, device: String) -> String? {
        guard let console = console(of: plan) else { return nil }
        let mine = console + userHalf(of: .primary)
        var ids = [plan.userSlot: mine]
        if plan.userSlot != .primary, mine == device + userHalf(of: .primary) { ids[.primary] = device + userHalf(of: plan.userSlot) }
        return UserSlot.allCases.map { ids[$0] ?? "" }.joined(separator: ",")
    }

    static func all(of plan: SessionPlan, device: String) -> [UserSlot: String] {
        let chosen = users(of: plan, device: device)?.split(separator: ",", omittingEmptySubsequences: false).map(String.init) ?? []
        return Dictionary(uniqueKeysWithValues: zip(UserSlot.allCases, chosen + Array(repeating: "", count: UserSlot.allCases.count - chosen.count)).map { slot, id in
            (slot, id.isEmpty ? device + userHalf(of: slot) : id)
        })
    }

    private static func console(of plan: SessionPlan) -> String? {
        if let user = plan.consoleUser, valid(user) { return user.lowercased() }
        guard plan.userIDPolicy == .followsPerson, let person = plan.onlineIdentity else { return nil }
        return derived(from: person)
    }

    static func userHalf(of slot: UserSlot) -> String {
        hex(withUnsafeBytes(of: (firstUser + UInt64(slot.rawValue - 1)).bigEndian) { Array($0) })
    }

    static func derived(from person: PersonRef) -> String {
        hex(SHA256.hash(data: Data("nxnative-device-uid:\(person.rawValue)".utf8)).prefix(8))
    }

    static func stored(in folder: URL) -> String? {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(fileName), encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return valid(id) ? id : nil
    }

    package static func device(_ places: EngineFolders) -> String {
        if let text = stored(in: places.root) { return text }
        let made = hex((0..<8).map { _ in UInt8.random(in: .min ... .max) })
        try? FileManager.default.createDirectory(at: places.root, withIntermediateDirectories: true)
        try? Data(made.utf8).write(to: places.root.appendingPathComponent(fileName), options: .atomic)
        return made
    }

    static func adopt(_ identity: String, places: EngineFolders) throws(Reason) {
        try store(identity, in: places.root)
    }

    static func store(_ identity: String, in folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(identity.utf8).write(to: folder.appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    static func valid(_ text: String) -> Bool {
        text.count == 16 && text.allSatisfy(\.isHexDigit)
    }

    private static func hex<Bytes: Sequence<UInt8>>(_ bytes: Bytes) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
