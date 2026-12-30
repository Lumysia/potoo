import Foundation
import PotooInterface

/// Remembers what this copy has made the system ask for, where the system reports the same before
/// the question and after a no.
extension Identifier where Tag == PermissionTag {
    private var askedKey: String { "permission.asked.\(rawValue)" }

    var wasAsked: Bool { UserDefaults.standard.bool(forKey: askedKey) }

    func noteAsked() {
        if !wasAsked { UserDefaults.standard.set(true, forKey: askedKey) }
    }
}
