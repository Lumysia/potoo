import Crypto
import Foundation
import PotooInterface

/// The ids a game knows its users by, 32 hex digits each: the console's half, then the user's.
/// Games keep them in their saves (Animal Crossing's residents), so a player whose save follows
/// them needs the same one on every device and in any slot.
enum DeviceUID {
    /// The user's half of the first slot; each slot after it adds one.
    private static let firstUser: UInt64 = 0x7862_6c00_0000_0001

    /// The engine's list of user ids for a session, one entry per slot with nothing for the ones
    /// that keep this device's; nil when all do. Only the player who plays can have another: the
    /// one the game's save already names, or the one that follows who they are.
    static func users(of plan: SessionPlan, device: String) -> String? {
        guard let console = console(of: plan) else { return nil }
        let mine = console + userHalf(of: .primary)
        var ids = [plan.userSlot: mine]
        if plan.userSlot != .primary, mine == device + userHalf(of: .primary) { ids[.primary] = device + userHalf(of: plan.userSlot) }
        return UserSlot.allCases.map { ids[$0] ?? "" }.joined(separator: ",")
    }

    private static func console(of plan: SessionPlan) -> String? {
        if let user = plan.consoleUser, valid(user) { return user.lowercased() }
        guard plan.userIDPolicy == .followsPerson, let person = plan.onlineIdentity else { return nil }
        return derived(from: person)
    }

    static func userHalf(of slot: UserSlot) -> String {
        hex(withUnsafeBytes(of: (firstUser + UInt64(slot.rawValue - 1)).bigEndian) { Array($0) })
    }

    static func derived(from person: PersonID) -> String {
        hex(SHA256.hash(data: Data("nxnative-device-uid:\(person.rawValue)".utf8)).prefix(8))
    }

    static func device(_ places: NxnativePlaces) -> String {
        let file = places.root.appendingPathComponent("device-uid")
        if let text = try? String(contentsOf: file, encoding: .utf8), valid(text) { return text }
        let made = hex((0..<8).map { _ in UInt8.random(in: .min ... .max) })
        try? FileManager.default.createDirectory(at: places.root, withIntermediateDirectories: true)
        try? Data(made.utf8).write(to: file, options: .atomic)
        return made
    }

    static func adopt(_ identity: String, places: NxnativePlaces) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: places.root, withIntermediateDirectories: true)
            try Data(identity.utf8).write(to: places.root.appendingPathComponent("device-uid"), options: .atomic)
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
