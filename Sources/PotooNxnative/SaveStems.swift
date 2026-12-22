import Crypto
import Foundation
import PotooInterface

/// What the engine calls each player's save in the cloud: a digest of who they are, the same on
/// every device, that names nobody.
enum SaveStems {
    static let none = "-"

    static func stem(of person: PersonID) -> String {
        "p_" + SHA256.hash(data: Data("potoo-saves:\(person.rawValue)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The engine's list of who each user is, one entry per slot.
    static func users(_ people: [UserSlot: PersonID]) -> String {
        UserSlot.allCases.map { people[$0].map(stem) ?? none }.joined(separator: ",")
    }
}

extension SavePart {
    /// The engine's number for the save: its users from 0, or -1 for the device's.
    var engineNumber: Int32 { Int32(rawValue - 1) }
}
