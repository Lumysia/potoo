import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

extension PlayerAvatar {
    /// Only friends can fetch a person's photo.
    public init(of person: Person) {
        self = PlayerAvatar(of: person.profile) ?? PlayerAvatar.derived(from: person.id.description)
        if person.relation == .friend { photo = person.profile.avatar.map(PlayerPhoto.init) }
    }

    public static func derived(of person: PersonID) -> PlayerAvatar { derived(from: person.description) }

    public static let group = "person.2"

    public init(of group: GroupID, photo: FileRef?) {
        self = PlayerAvatar(animal: Self.group, color: Self.derived(from: group.description).color, photo: photo.map(PlayerPhoto.init))
    }

    static func derived(from key: String) -> PlayerAvatar {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        let animals = PlayerAvatar.animals
        let colors = PlayerAvatar.colors
        let pair = Int(hash % UInt64(animals.count * colors.count))
        return PlayerAvatar(animal: animals[pair % animals.count], color: colors[pair / animals.count])
    }
}

