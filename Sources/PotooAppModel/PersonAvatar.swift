import Foundation
import PotooBurrow
import PotooInterface
import struct BurrowCore.Person
import enum BurrowCore.Presence
import typealias BurrowCore.PersonID
import typealias BurrowCore.GroupID
import struct BurrowCore.FileRef

extension PlayerAvatar {
    /// The picture a person is drawn with: the one their profile carries, or a stable animal and
    /// colour taken from their key, so every person has a picture and two friends rarely share one.
    /// Only a friend's photo is used, since only friends can fetch it.
    public init(of person: Person) {
        self = PlayerAvatar(of: person.profile) ?? PlayerAvatar.derived(from: person.id.description)
        if person.relation == .friend { photo = person.profile.avatar.map(PlayerPhoto.init) }
    }

    /// The picture drawn for a key nobody has a profile for.
    public static func derived(of person: BurrowCore.PersonID) -> PlayerAvatar { derived(from: person.description) }

    /// The symbol a group is drawn with in place of an animal.
    public static let group = "person.2"

    /// The picture a group is drawn with: the photo its admins set, over a colour of its own
    /// taken from its id, so groups without a photo still tell apart.
    public init(of group: BurrowCore.GroupID, photo: FileRef?) {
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

extension Person {
    /// What a friend is playing, from their presence.
    public var playing: PlayingStatus? {
        guard case .online(let activity?) = presence else { return nil }
        return try? PlayingStatus.decoded(from: activity.payload, version: PlayingStatus.descriptor.version)
    }

    /// The name of the game a friend is playing.
    public var playingGame: String? { playing?.gameName }
}
