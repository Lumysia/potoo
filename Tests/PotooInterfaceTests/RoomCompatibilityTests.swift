import Foundation
import PotooInterface
import Testing

struct RoomCompatibilityTests {
    @Test func aBuildNamedInEitherCaseIsOneBuild() {
        let capitals = RoomCompatibility(gameBuild: "6C4BC35D955FABDE"), small = RoomCompatibility(gameBuild: "6c4bc35d955fabde")
        #expect(capitals.meets(small) && capitals.difference(from: small) == nil)
        #expect(PublicRoomDetails.topics(title: "a", compatibility: capitals) == PublicRoomDetails.topics(title: "a", compatibility: small))
    }

    @Test func buildsOfOneGameVersionFitAcrossEnginesAndPlatforms() {
        let iPhone = ArtifactManifest(engine: "made-up", engineCommit: "aaaa111", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:11", chunks: [])
        let mac = ArtifactManifest(engine: "made-up", engineCommit: "bbbb222", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:22", chunks: [])
        let folder = URL(filePath: "/made-up")
        let installed = [iPhone, mac].map { InstalledBuild(request: "request-1", artifact: $0, files: [:], folder: folder) }
        #expect(installed[0].compatibility(gameplayMods: nil, sharedPlay: nil) == installed[1].compatibility(gameplayMods: nil, sharedPlay: nil))
    }

    @Test func aRefusalNamesThePartThatDiffers() {
        let room = RoomCompatibility(gameBuild: "b1", gameplayMods: nil, roomProtocol: 2)
        #expect(RoomCompatibility(gameBuild: "b2", roomProtocol: 2).mismatch(with: room)?.details["part"] == "game-version")
        #expect(RoomCompatibility(gameBuild: "b1", gameplayMods: "sha256:mm", roomProtocol: 2).mismatch(with: room)?.details["part"] == "gameplay-mods")
        #expect(RoomCompatibility(gameBuild: "b1", roomProtocol: 1).mismatch(with: room)?.details["part"] == "room-protocol")
        #expect(RoomCompatibility(gameBuild: "b1", roomProtocol: 2).mismatch(with: room) == nil)
    }

    @Test func gamesThatShareAnIdFitAtOneVersionThoughTheirBuildsDiffer() {
        let mine = RoomCompatibility(gameBuild: "b1", sharedPlay: SharedPlay(ids: ["A"], version: "4.0.0"))
        func theirs(_ ids: [String], _ version: String, mods: Digest? = nil) -> RoomCompatibility {
            RoomCompatibility(gameBuild: "b2", gameplayMods: mods, sharedPlay: SharedPlay(ids: ids, version: version))
        }
        #expect(mine.meets(theirs(["B", "A"], "4.0.0")) && mine.difference(from: theirs(["B", "A"], "4.0.0")) == nil)
        #expect(mine.meets(theirs(["A"], "3.0.1")) && mine.difference(from: theirs(["A"], "3.0.1")) == .gameVersion)
        #expect(mine.difference(from: theirs(["A"], "4.0.0", mods: "sha256:mm")) == .gameplayMods)
        #expect(!mine.meets(theirs(["B"], "4.0.0")) && mine.difference(from: theirs(["B"], "4.0.0")) == .gameVersion)
        #expect(!mine.meets(RoomCompatibility(gameBuild: "b2")))
    }

    @Test func pairedGamesListTheirPublicRoomsUnderACommonTopic() {
        func topics(_ title: TitleID, _ build: GameBuildID, _ ids: [String]) -> Set<String> {
            Set(PublicRoomDetails.topics(title: title, compatibility: RoomCompatibility(gameBuild: build, sharedPlay: SharedPlay(ids: ids, version: "4.0.0"))))
        }
        #expect(!topics("0100aaaa00010000", "b1", ["A"]).isDisjoint(with: topics("0100bbbb00010000", "b2", ["A", "B"])))
        #expect(topics("0100aaaa00010000", "b1", ["A"]).isDisjoint(with: topics("0100bbbb00010000", "b2", ["B"])))
        #expect(topics("0100aaaa00010000", "b1", []).isDisjoint(with: topics("0100aaaa00010000", "b2", [])))
    }
}
