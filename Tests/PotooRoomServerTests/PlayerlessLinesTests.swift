import Testing
@testable import PotooRoomServer

@Suite struct PlayerlessLinesTests {
    @Test(arguments: ["search joins gathering 3: mode 2 attributes [1, 2, 3], 1 criteria: mode 2 attributes [2 ; ] method 5", "browse finds 1: mode 2 attributes [ ; ] method 5", "opens gathering 3: mode 2 attributes [1, 2]", "island service POST lands -> 200, given [name, region]", "first call /nn.npln.auth.v1.Auth/SignIn -> ok", "match player 2 joins room 1 of private_match_config, 2 of 10"])
    func keepsWhatASearchAskedForAndFound(_ line: String) {
        #expect(PlayerlessLines.event(from: "room server: " + line) == line)
    }

    @Test(arguments: ["room server: 0xb says: search for me", "room server: player 0xb joined gathering 3", "room server: 0xb BrowseMatchmakeSession ok", "search joins gathering 3"])
    func leavesOutEveryLineThatCouldNameAPlayer(_ line: String) {
        #expect(PlayerlessLines.event(from: line) == nil)
    }
}
