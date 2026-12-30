import Foundation
import PotooInterface
import PotooPSP
import Testing
@testable import PotooPPSSPP

struct PSPRegionTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("psp-regions-\(UUID().uuidString)", isDirectory: true)

    /// What a room of this disc asks for.
    private func room(_ disc: String, _ version: String, updated: Bool = false) throws -> RoomCompatibility {
        let install = root.appendingPathComponent(UUID().uuidString, isDirectory: true), assets = install.appendingPathComponent(PSPGame.assets, isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data(#"{"ULES01408":"ULUS10511","NPJH50263":"ULUS10511"}"#.utf8).write(to: assets.appendingPathComponent(PSPRegions.file))
        if updated { try FileManager.default.createDirectory(at: install.appendingPathComponent(PSPGame.update), withIntermediateDirectories: true) }
        let artifact = ArtifactManifest(engine: .ppsspp, engineCommit: "a", title: TitleID("PSP-\(disc)"), gameBuild: GameBuildID("\(disc)-\(version)"), buildKey: "key", chunks: [], engineData: Data())
        let build = InstalledBuild(request: "request", artifact: artifact, files: [:], folder: install)
        return build.compatibility(gameplayMods: nil, sharedPlay: PSPEngine(.app).sharedPlay(of: build))
    }

    @Test func discsOfTwoRegionsPlayTogether() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let europe = try room("ULES01408", "1.00"), japan = try room("NPJH50263", "1.01"), america = try room("ULUS10511", "1.02")
        #expect(europe.difference(from: japan) == nil && japan.difference(from: america) == nil)
        #expect(europe.difference(from: try room("ULUS10511", "1.03", updated: true)) == .gameVersion)
        let alone = try room("ULUS00001", "1.00")
        #expect(alone.sharedPlay == nil && alone.difference(from: europe) == .gameVersion)
    }

    @Test func guestsPlayWhereTheGameRunsInTheApp() {
        #expect(PSPEngine(.framework).capabilities.contains(.guests) && !PSPEngine(.app).capabilities.contains(.guests))
    }

    @Test func onlyADiscHasCheats() {
        let engine = PSPEngine(.app)
        #expect(engine.capabilities(of: "PSP-ULUS10511").contains(.cheats))
        #expect(!engine.capabilities(of: "PSP-HB0123456789AB").contains(.cheats))
    }
}
