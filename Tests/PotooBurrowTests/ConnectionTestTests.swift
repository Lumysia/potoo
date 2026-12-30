import Testing
@testable import PotooBurrow

struct ConnectionTestTests {
    @Test func theLongestSilenceCountsAcrossTheEnds() {
        #expect(ConnectionTest.longestGap(from: 0, to: 10, among: [1.1, 2.3, 6]).rounded() == 4000)
        #expect(ConnectionTest.longestGap(from: 5, to: 10, among: [1, 8, 9.5]).rounded() == 7000)
        #expect(ConnectionTest.longestGap(from: 0, to: 3, among: []) == 3000)
    }
}
