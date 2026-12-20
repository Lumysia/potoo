#if canImport(Darwin)
import Foundation
import PotooInterface
import Testing
@testable import PotooAssembly

struct SavesEngineTests {
    @Test func aSaveForAGameNotInstalledHereIsPutInItsSlotByTheDevicesEngine() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("saves-engine-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try await Assembly.open(root: root, deviceClass: .mac, firstPlayerName: "Player 1")
        let title: TitleID = "0100000000aa0000"
        #expect(await app.installer.state(of: title).current == nil)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("a journey on day 12".utf8).write(to: outside.appendingPathComponent("main"))

        let put = try await app.saves.adoptOutsideSave(outside, of: title, slot: .primary, digest: Digest("outside-1"), taken: Date())

        let history = try await app.saves.lineage(of: title, slot: .primary)
        #expect(history.heads.map(\.digest) == [put.digest])
        #expect(history.heads.first?.origin == .converted)
    }
}
#endif
