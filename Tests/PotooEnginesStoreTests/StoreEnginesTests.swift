import Foundation
import PotooEnginesStore
import PotooFakes
import PotooInterface
import Testing

struct StoreEnginesTests {
    private struct NoHistory: SaveHistoryWriter {
        func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef, in folder: URL) async throws(Reason) {}
    }

    @Test func onlyEnginesTheAppCarriesAreIn() throws {
        let folder = FileManager.default.temporaryDirectory
        let set = linkedEngines(at: EnginePlace(root: folder, caches: folder, screenshots: nil, history: NoHistory(), files: FakeSharedFiles()))

        #expect(set.engines.allSatisfy { $0.id == "ppsspp" })
        #expect(set.platforms.allSatisfy { $0.id == "psp" })
        #expect(set.roomServers.count == set.engines.count)
        #expect(!set.usesBuildHosts && !set.takesDownloadedCode)
        #expect(set.gameSigning == nil)
        #expect(set.systemFiles == nil)
        #expect(set.amiibo == nil)
    }
}
