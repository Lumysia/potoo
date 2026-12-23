import PotooAppModel
import PotooInterface
import Testing

struct UpdateBatchTests {
    private let small = GameUpdate(estimate: .init(download: 120, remakesShaders: false))
    private let large = GameUpdate(estimate: .init(download: 2800, remakesShaders: true))

    @Test func smallUpdatesGoStraightThrough() {
        #expect(!UpdateBatch([small, small]).needsConfirmation)
        #expect(!UpdateBatch([small, GameUpdate()]).needsConfirmation)
        #expect(!UpdateBatch([]).needsConfirmation)
    }

    @Test func aLargeUpdateAsksWithTheWholeDownloadAndHowManyAreLarge() {
        let batch = UpdateBatch([small, large, large])
        #expect(batch.needsConfirmation && batch.isComplete)
        #expect(batch.games == 3 && batch.large == 2 && batch.download == 5720)
    }

    @Test func anUpdateOfUnknownSizeMakesTheTotalALeast() {
        let batch = UpdateBatch([large, GameUpdate()])
        #expect(batch.needsConfirmation && !batch.isComplete)
        #expect(batch.games == 2 && batch.large == 1 && batch.download == 2800)
    }
}
