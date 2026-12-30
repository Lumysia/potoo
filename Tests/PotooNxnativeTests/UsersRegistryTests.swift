import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct UsersRegistryTests {
    @Test func everyPlayerIsListedUnderTheirSlot() {
        let text = UsersRegistry.text([.primary: "Mira", UserSlot(rawValue: 3)!: "伊内斯"])
        #expect(text == "nxnative-users-2 05\nname 1 Mira\nname 3 伊内斯\n")
    }

    @Test func aSlotNobodyHasIsNotListed() {
        #expect(UsersRegistry.text([UserSlot(rawValue: 2)!: "Ines"]) == "nxnative-users-2 02\nname 2 Ines\n")
    }

    @Test func noPlayersLeavesTheEnginesOwn() throws {
        #expect(UsersRegistry.text([:]) == nil)
        let save = FileManager.default.temporaryDirectory.appendingPathComponent("users-\(UUID().uuidString)/save", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: save.deletingLastPathComponent()) }
        try UsersRegistry.write([:], save: save)
        #expect(!FileManager.default.fileExists(atPath: save.path + ".users"))
        try UsersRegistry.write([.primary: "Mira"], save: save)
        #expect(try String(contentsOfFile: save.path + ".users", encoding: .utf8) == "nxnative-users-2 01\nname 1 Mira\n")
    }
}
