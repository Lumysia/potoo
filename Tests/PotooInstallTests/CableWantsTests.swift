import Foundation
import PotooInstall
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing

struct CableWantsTests {
    @Test
    func theListHoldsWhatTheDownloadStillNeedsInFetchOrderAndEmptiesWhenItEnds() async throws {
        let announced = Mutex(0)
        let rig = try await Rig.make { announced.withLock { $0 += 1 } }
        await rig.client.gate.trap(.fetch)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        let list = try wants(in: rig)
        let fetched = await rig.client.fetched
        #expect(list.wants.count > 1)
        #expect(list.wants.first?.digest == fetched.first)
        #expect(list.wants.allSatisfy { $0.from == 0 && $0.folder.hasPrefix("partial/") })
        #expect(announced.withLock { $0 } > 0)
        await rig.client.gate.release(.fetch)
        try await eventually { await rig.state().current != nil }
        try await eventually { try wants(in: rig).wants.isEmpty }
        await rig.finish()
    }

    @Test
    func anInstallerThatKeepsNoListWritesNone() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        #expect(!FileManager.default.fileExists(atPath: listFile(of: rig).path))
        await rig.finish()
    }

    private func listFile(of rig: Rig) -> URL {
        rig.storage.folder(.installs).appending(path: CableWantList.fileName)
    }

    private func wants(in rig: Rig) throws -> CableWantList {
        try JSONDecoder().decode(CableWantList.self, from: Data(contentsOf: listFile(of: rig)))
    }
}
