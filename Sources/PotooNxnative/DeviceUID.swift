import Crypto
import Foundation
import PotooInterface

enum DeviceUID {
    static func of(_ plan: SessionPlan, places: NxnativePlaces) -> String {
        if let user = plan.consoleUser, valid(user) { return user.lowercased() }
        if plan.userIDPolicy == .followsPerson, let person = plan.onlineIdentity { return derived(from: person) }
        return device(places)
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
