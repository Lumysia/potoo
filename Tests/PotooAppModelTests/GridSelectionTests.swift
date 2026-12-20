import PotooAppModel
import Testing

struct GridSelectionTests {
    @Test func nothingSelectedStartsAtTheFirstWhicheverWayItMoves() {
        for direction in GridDirection.allCases {
            #expect(GridSelection.moved(from: nil, direction, columns: 3, count: 7) == 0)
        }
    }

    @Test func anEmptyGridSelectsNothing() {
        #expect(GridSelection.moved(from: nil, .down, columns: 3, count: 0) == nil)
        #expect(GridSelection.moved(from: 2, .right, columns: 3, count: 0) == nil)
    }

    @Test func aSelectionThatIsNoLongerThereStartsAtTheFirst() {
        #expect(GridSelection.moved(from: 9, .left, columns: 3, count: 7) == 0)
    }

    @Test func sidewaysMovesStopAtTheEnds() {
        #expect(GridSelection.moved(from: 0, .left, columns: 3, count: 7) == 0)
        #expect(GridSelection.moved(from: 1, .left, columns: 3, count: 7) == 0)
        #expect(GridSelection.moved(from: 6, .right, columns: 3, count: 7) == 6)
        #expect(GridSelection.moved(from: 2, .right, columns: 3, count: 7) == 3)
    }

    @Test func upAndDownMoveARowAndStopAtTheTopAndBottom() {
        #expect(GridSelection.moved(from: 4, .up, columns: 3, count: 7) == 1)
        #expect(GridSelection.moved(from: 1, .up, columns: 3, count: 7) == 1)
        #expect(GridSelection.moved(from: 1, .down, columns: 3, count: 7) == 4)
        #expect(GridSelection.moved(from: 6, .down, columns: 3, count: 7) == 6)
    }

    @Test func downFromAFullRowToAShorterLastRowLandsOnItsLastGame() {
        #expect(GridSelection.moved(from: 5, .down, columns: 3, count: 7) == 6)
        #expect(GridSelection.moved(from: 4, .down, columns: 3, count: 7) == 6)
    }

    @Test func oneColumnMovesByGameUpAndDown() {
        #expect(GridSelection.moved(from: 1, .down, columns: 1, count: 3) == 2)
        #expect(GridSelection.moved(from: 1, .up, columns: 1, count: 3) == 0)
    }
}
