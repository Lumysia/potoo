import Foundation
import PotooInterface
import Testing
@testable import PotooAssembly

struct PlayerPlaceTests {
    @Test func anIdentityMadeWithFileSecretsIsFoundByThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("player-place-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let place = PlayerPlace(root: root, player: "player-one")
        #expect(place.holdsFileSecrets == false)
        let secrets = place.identityFolder.appendingPathComponent("secrets/player-one", isDirectory: true)
        try FileManager.default.createDirectory(at: secrets, withIntermediateDirectories: true)
        #expect(place.holdsFileSecrets == false)
        try Data("key".utf8).write(to: secrets.appendingPathComponent("device-key"))
        #expect(place.holdsFileSecrets)
        #expect(PlayerPlace(root: root, player: "player-two").holdsFileSecrets == false)
    }
}
