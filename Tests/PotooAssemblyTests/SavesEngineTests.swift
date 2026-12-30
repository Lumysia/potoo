#if canImport(Darwin)
import Foundation
import PotooEnginesOpen
import PotooInterface
import Testing
@testable import PotooAssembly

struct SavesEngineTests {
    @Test func aSaveForAGameNotInstalledHereIsPutInItsSlotByTheDevicesEngine() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("saves-engine-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try await Assembly.open(root: root, deviceClass: .mac, engines: linkedEngines, hasICloud: false, firstPlayerName: "Player 1")
        let title: TitleID = "0100000000aa0000"
        #expect(await app.installer.state(of: title).current == nil)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("save"), withIntermediateDirectories: true)
        try Data("a journey on day 12".utf8).write(to: outside.appendingPathComponent("save/main"))
        let found = try #require(try await app.saves.findSaves(in: outside, of: title).first)

        let put = try #require(try await app.saves.importSave(found, of: title, slot: .primary))
        #expect(put.digest == found.digest)

        let history = try await app.saves.lineage(of: title, part: .player(.primary))
        #expect(history.heads.map(\.digest) == [put.digest])
        #expect(history.heads.first?.origin == .converted)
    }
}
#endif
