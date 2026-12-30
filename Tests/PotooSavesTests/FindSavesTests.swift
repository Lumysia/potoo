import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

struct FindSavesTests {
    private let platforms = try! GamePlatforms([GamePlatform(id: "kite", name: "Kite"), GamePlatform(id: "gull", name: "Gull")])
    private let kite = FakeEngineRuntime(engine: "kite", device: "device"), gull = FakeEngineRuntime(engine: "gull", device: "device")

    private func find(_ files: [String], in name: String, keepers: [any EngineRuntime]) async throws -> [FoundSave] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("find-saves-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent(name, isDirectory: true)
        for file in files {
            let place = source.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("day 12".utf8).write(to: place)
        }
        let scenario = try await FakeScenario.standard()
        let station = try Station(scenario.device, cloud: scenario.cloud, platforms: platforms, keepers: keepers)
        return try await station.saves.findSaves(in: source, of: nil)
    }

    @Test func aFolderNamedWithAKnownTitleGoesToThatGame() async throws {
        #expect(try await find(["save"], in: "KITE-0100123456789000", keepers: [gull, kite]).map(\.title) == ["KITE-0100123456789000"])
    }

    @Test func bareFilesAreOneSaveWithoutAGameHoweverManyEnginesLook() async throws {
        let found = try await find(["save"], in: "backup", keepers: [gull, kite])
        #expect(found.count == 1 && found.allSatisfy(\.isUnplaced))
    }

    @Test func filesThatNameTheirGameWinOverAGuess() async throws {
        let found = try await find(["other/save", "0100123456789000/save"], in: "backup", keepers: [gull, kite])
        #expect(!found.isEmpty && found.allSatisfy { $0.title == "0100123456789000" })
    }

    @Test func withoutAnEngineThatKeepsSavesNothingIsGuessed() async throws {
        await #expect(throws: Reason.unknownEngine) { _ = try await find(["save"], in: "backup", keepers: []) }
    }
}
