import Crypto
import Foundation
import PotooInterface

package enum SaveStems {
    package static let none = "-"

    package static func stem(of person: PersonRef) -> String {
        "p_" + SHA256.hash(data: Data("potoo-saves:\(person.rawValue)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    package static func users(_ people: [UserSlot: PersonRef]) -> String {
        UserSlot.allCases.map { people[$0].map(stem) ?? none }.joined(separator: ",")
    }
}

extension SavePart {
    var engineNumber: Int32 { Int32(rawValue - 1) }
}
