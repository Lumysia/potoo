import Testing
@testable import PotooRoomServer

@Suite struct MatchmakingLinesTests {
    @Test(arguments: ["search joins gathering 3: mode 2 attributes [1, 2, 3], 1 criteria: mode 2 attributes [2 ; ] method 5", "browse finds 1: mode 2 attributes [ ; ] method 5"])
    func keepsWhatASearchAskedForAndFound(_ line: String) {
        #expect(MatchmakingLines.event(from: "room server: " + line) == line)
    }

    @Test(arguments: ["room server: 0xb says: search for me", "room server: player 0xb joined gathering 3", "room server: 0xb BrowseMatchmakeSession ok", "search joins gathering 3"])
    func leavesOutEveryLineThatCouldNameAPlayer(_ line: String) {
        #expect(MatchmakingLines.event(from: line) == nil)
    }
}
