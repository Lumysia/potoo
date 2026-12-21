import Foundation
import PotooInterface
import Testing

struct PlayerAvatarTests {
    @Test func aPhotoIsNamedByItsDigestAndKeptAlongsideTheAnimal() throws {
        let avatar = PlayerAvatar(animal: "cat", color: "blue", photo: PlayerPhoto(digest: "ab12", size: 20_000))
        #expect(avatar.photo?.fileName == "ab12.jpg")
        #expect(try Wire.decode(PlayerAvatar.self, from: Wire.encode(avatar)) == avatar)
    }

    @Test func anAvatarStoredBeforePhotosExistedReadsAsOneWithout() throws {
        let stored = Data(#"{"animal":"cat","color":"blue"}"#.utf8)
        #expect(try Wire.decode(PlayerAvatar.self, from: stored) == PlayerAvatar(animal: "cat", color: "blue"))
    }

    @Test func theNextPictureIgnoresPhotos() {
        let photo = PlayerPhoto(digest: "ab12", size: 1)
        let taken = [PlayerAvatar(animal: PlayerAvatar.animals[0], color: PlayerAvatar.colors[0], photo: photo)]
        let next = PlayerAvatar.next(after: taken)
        #expect(next.photo == nil)
        #expect((next.animal, next.color) != (PlayerAvatar.animals[0], PlayerAvatar.colors[0]))
    }

    @Test func theNextPictureIsOneNobodyHas() {
        let all = PlayerAvatar.animals.flatMap { animal in PlayerAvatar.colors.map { PlayerAvatar(animal: animal, color: $0) } }
        for left in all.prefix(5) {
            #expect(PlayerAvatar.next(after: all.filter { $0 != left }) == left)
        }
    }
}
