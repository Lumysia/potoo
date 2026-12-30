import Foundation
import PotooInterface
@testable import PotooKeeping
@testable import PotooNxnative
import Testing

struct ControlPlayTests {
    private func control(_ ids: [UInt64], version: String) -> Data {
        var data = Data(count: 0x4000)
        data.replaceSubrange(0x3060..<(0x3060 + version.utf8.count), with: Data(version.utf8))
        for (index, id) in ids.enumerated() {
            let start = 0x30B0 + index * 8
            data.replaceSubrange(start..<(start + 8), with: (0..<8).map { UInt8(truncatingIfNeeded: id >> (8 * $0)) })
        }
        return data
    }

    @Test func aGameListsEachIdItPlaysUnderOnce() {
        let first: UInt64 = 0x0100_AAAA_0001_0000, second: UInt64 = 0x0100_BBBB_0001_0000
        let mine = ControlPlay.sharedPlay(in: control([first] + Array(repeating: second, count: 7), version: "4.0.0"), of: "0100bbbb00010000")
        #expect(mine?.ids == ["0100AAAA00010000", "0100BBBB00010000"])
        #expect(mine?.version == "4.0.0")
    }

    @Test func anEmptyFirstIdStandsForTheGameItselfAndUnusedOnesCountForNothing() {
        let read = ControlPlay.sharedPlay(in: control([0, .max, 0, 0, 0, 0, 0, 0], version: "1.0.0"), of: "0100aaaa00010000")
        #expect(read?.ids == ["0100AAAA00010000"])
    }

    @Test func controlDataWithoutAVersionOrCutShortNamesNoOtherGame() {
        #expect(ControlPlay.sharedPlay(in: control([1], version: ""), of: "0100aaaa00010000") == nil)
        #expect(ControlPlay.sharedPlay(in: Data(count: 0x3070), of: "0100aaaa00010000") == nil)
    }
}
