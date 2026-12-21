import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import typealias BurrowCore.PersonID
import struct BurrowCore.RecordSet

/// The friends the player keeps at the top of the list: a set Burrow syncs to all of the player's
/// devices and to nobody else.
enum FavoriteFriends {
    private static let kind = RecordSet<FavoriteFriend>(FavoriteFriend.self)

    /// Hands over the favourites now and again after each change, from this device or another.
    static func follow(on burrow: Burrow, _ take: (Set<BurrowCore.PersonID>) -> Void) async {
        if let current = try? await burrow.data.elements(in: kind) { take(people(in: current)) }
        for await current in burrow.data.changes(in: kind) { take(people(in: current)) }
    }

    static func set(_ favorite: Bool, _ person: BurrowCore.PersonID, on burrow: Burrow) async throws(BurrowError) {
        let record = FavoriteFriend(person: PotooInterface.PersonID(person.description))
        if favorite {
            try await burrow.data.insert(record, into: kind)
        } else {
            try await burrow.data.remove(record, from: kind)
        }
    }

    private static func people(in records: Set<FavoriteFriend>) -> Set<BurrowCore.PersonID> {
        Set(records.compactMap { BurrowCore.PersonID($0.person.rawValue) })
    }
}
