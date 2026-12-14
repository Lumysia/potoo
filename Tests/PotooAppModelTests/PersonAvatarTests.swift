import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PersonAvatarTests {
    private func person(_ profile: Profile = Profile(name: "Ines")) -> Person {
        Person(id: FakeScenario.fresh("x").me, profile: profile, relation: .friend)
    }

    @Test func aProfilePictureIsUsedAsItIs() {
        let chosen = PlayerAvatar(animal: "hare", color: "teal")
        let carried = person(Profile(name: "Ines", appFields: ["potoo.avatar": Data("hare/teal".utf8)]))
        #expect(PlayerAvatar(of: carried) == chosen)
    }

    @Test func aPersonWithoutOneIsDrawnTheSameWayEveryTime() {
        let someone = person()
        #expect(PlayerAvatar(of: someone) == PlayerAvatar(of: someone))
        let known = PlayerAvatar(of: someone)
        #expect(PlayerAvatar.animals.contains(known.animal) && PlayerAvatar.colors.contains(known.color))
    }

    @Test func differentKeysSpreadOverTheAnimalsAndColours() {
        let drawn = Set((0..<200).map { _ in PlayerAvatar(of: person()) })
        #expect(drawn.count > 50)
        #expect(Set(drawn.map(\.animal)).count == PlayerAvatar.animals.count)
        #expect(Set(drawn.map(\.color)).count == PlayerAvatar.colors.count)
    }
}
