import PotooAppModel
import PotooInterface
import Testing

@Suite struct GameStorageTests {
    func offer(_ kind: Reclaimable.Kind, bytes: Int64, shared: Int64 = 0) -> Reclaimable {
        Reclaimable(title: "0100f00d00010000", kind: kind, bytes: bytes, shared: shared, builds: [])
    }

    @Test func aGameTheHostHoldsStillShowsItsWholeSize() {
        let storage = GameStorage(offers: [offer(.installed, bytes: 89, shared: 11_000)])
        #expect(storage.game == 11_089)
        #expect(storage.shared == 11_000)
        #expect(storage.total == 11_089)
        #expect(!storage.isEmpty)
    }

    @Test func thePreviousVersionAndTheCachesAreCountedByTheirSizeOnDisk() throws {
        let storage = GameStorage(offers: [
            offer(.installed, bytes: 100, shared: 1_000),
            offer(.fallback, bytes: 30, shared: 200),
            offer(.cache, bytes: 500),
        ])
        #expect(storage.game == 870)
        #expect(storage.previousVersion?.size == 230)
        #expect(storage.shared == 1_000)
        #expect(storage.total == 1_600)
    }

    @Test func aGameNoOneSharesHasNothingShared() {
        let storage = GameStorage(offers: [offer(.installed, bytes: 500)])
        #expect(storage.game == 500)
        #expect(storage.shared == 0)
    }
}
