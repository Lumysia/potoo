import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooAssembly

struct UnfinishedPlayerTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("unfinished-\(UUID().uuidString)", isDirectory: true)
    let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "blue"))

    func undone(_ unfinished: UnfinishedPlayer) async throws -> [PlayerID] {
        var undone: [PlayerID] = []
        try await unfinished.settle(players: FakePlayers([ines])) { undone.append($0) }
        return undone
    }

    @Test func onlyThePlayerWhoWasNeverAddedIsUndoneAndOnlyOnce() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let unfinished = UnfinishedPlayer(root: root)
        #expect(try await undone(unfinished).isEmpty)
        try unfinished.note("mira")
        #expect(try await undone(unfinished) == ["mira"])
        #expect(try await undone(unfinished).isEmpty)
        try unfinished.note(ines.id)
        #expect(try await undone(unfinished).isEmpty, "a player who was added after all is kept")
        for damaged in ["", "..", "a/b"] {
            try unfinished.note(PlayerID(damaged))
            #expect(try await undone(unfinished).isEmpty)
        }
    }

    @Test func aPlayerWhoCouldNotBeUndoneIsTriedAgain() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let unfinished = UnfinishedPlayer(root: root)
        try unfinished.note("mira")
        await #expect(throws: Reason.busy) {
            try await unfinished.settle(players: FakePlayers([ines])) { _ throws(Reason) in throw .busy }
        }
        #expect(try await undone(unfinished) == ["mira"])
    }
}
