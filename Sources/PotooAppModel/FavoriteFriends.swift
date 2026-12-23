import BurrowCore
import PotooBurrow
import PotooInterface

enum FavoriteFriends {
    private static let kind = RecordSet<FavoriteFriend>(FavoriteFriend.self)

    static func follow(on burrow: Burrow, _ take: (Set<PersonID>) -> Void) async {
        if let current = try? await burrow.data.elements(in: kind) { take(people(in: current)) }
        for await current in burrow.data.changes(in: kind) { take(people(in: current)) }
    }

    static func set(_ favorite: Bool, _ person: PersonID, on burrow: Burrow) async throws(BurrowError) {
        let record = FavoriteFriend(person: PersonRef(person))
        if favorite {
            try await burrow.data.insert(record, into: kind)
        } else {
            try await burrow.data.remove(record, from: kind)
        }
    }

    private static func people(in records: Set<FavoriteFriend>) -> Set<PersonID> {
        Set(records.compactMap { PersonID($0.person) })
    }
}
