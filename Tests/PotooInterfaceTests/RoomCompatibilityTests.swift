import Foundation
import PotooInterface
import Testing

struct RoomCompatibilityTests {
    @Test func buildsOfOneGameVersionFitAcrossEnginesAndPlatforms() {
        let iPhone = ArtifactManifest(engine: "made-up", engineCommit: "aaaa111", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:11", chunks: [])
        let mac = ArtifactManifest(engine: "made-up", engineCommit: "bbbb222", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:22", chunks: [])
        let folder = URL(filePath: "/made-up")
        let installed = [iPhone, mac].map { InstalledBuild(request: "request-1", artifact: $0, files: [:], folder: folder) }
        #expect(installed[0].compatibility(gameplayMods: nil) == installed[1].compatibility(gameplayMods: nil))
    }

    @Test func aRefusalNamesThePartThatDiffers() {
        let room = RoomCompatibility(gameBuild: "b1", gameplayMods: nil, roomProtocol: 2)
        #expect(RoomCompatibility(gameBuild: "b2", roomProtocol: 2).mismatch(with: room)?.details["part"] == "game-version")
        #expect(RoomCompatibility(gameBuild: "b1", gameplayMods: "sha256:mm", roomProtocol: 2).mismatch(with: room)?.details["part"] == "gameplay-mods")
        #expect(RoomCompatibility(gameBuild: "b1", roomProtocol: 1).mismatch(with: room)?.details["part"] == "room-protocol")
        #expect(RoomCompatibility(gameBuild: "b1", roomProtocol: 2).mismatch(with: room) == nil)
    }
}
