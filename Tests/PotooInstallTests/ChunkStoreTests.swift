import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@testable import PotooInstall

@Suite(.timeLimit(.minutes(1)))
struct ChunkStoreTests {
    static let megabyte: Int64 = 1 << 20

    func chunk(_ name: String, megabytes: Int64) -> Chunk {
        Chunk(role: .code, digest: Digest(rawValue: "sha256:" + name), size: megabytes * Self.megabyte)
    }

    @Test func aDownloadUnderWayHoldsOnlyTheSpaceItStillNeeds() async throws {
        let rig = try await Rig.make()
        let store = await rig.installer.chunks
        let folder = await rig.installer.folder
        let first = chunk("first", megabytes: 8)
        let second = chunk("second", megabytes: 5)
        rig.storage.setAvailableBytes(FreeSpace.reserve + 8 * Self.megabyte)
        try await store.holding(Errand(.prepare, title: rig.title, request: "first"), missing: [first], from: rig.host.id, layout: 0) { () async throws(Reason) in
            do {
                let partial = try folder.startDownload(first.digest)
                try Data(repeating: 1, count: 6 << 20).write(to: partial)
            } catch {
                throw Reason(error)
            }
            rig.storage.setAvailableBytes(FreeSpace.reserve + 6 * Self.megabyte)
            await #expect(throws: Reason.self) {
                try await store.holding(Errand(.prepare, title: rig.title, request: "second"), missing: [second], from: rig.host.id, layout: 0) { () async throws(Reason) in }
            }
            rig.storage.setAvailableBytes(FreeSpace.reserve + 7 * Self.megabyte + 65_536)
            try await store.holding(Errand(.prepare, title: rig.title, request: "second"), missing: [second], from: rig.host.id, layout: 0) { () async throws(Reason) in }
        }
        await rig.finish()
    }

    @Test func whoeverFindsATransferBeingStoppedGetsOneOfTheirOwn() async throws {
        let rig = try await Rig.make()
        let store = await rig.installer.chunks
        let folder = await rig.installer.folder
        let data = Data("chunk".utf8)
        let chunk = Chunk(role: .code, digest: await rig.world.put(data), size: Int64(data.count))
        await rig.client.gate.trap(.fetch)
        let cancelled = Task { try await store.obtain(chunk, from: rig.host.id, for: "earlier") }
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        cancelled.cancel()
        try await eventually { await store.transfers[chunk.digest]?.isCancelled == true }
        let next = Task { try await store.obtain(chunk, from: rig.host.id, for: "later") }
        await rig.client.gate.release(.fetch)
        await #expect(throws: Reason.self) { try await cancelled.value }
        try await next.value
        #expect(folder.has(chunk.digest))
        await rig.finish()
    }

    @Test("removing a game while it downloads leaves no files once the download has stopped")
    func removalDuringADownload() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.fetch, after: 1)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        #expect(!rig.chunkFiles().isEmpty)
        try await rig.installer.delete(rig.title)
        await rig.client.gate.release(.fetch)
        try await eventually { rig.chunkFiles().isEmpty }
        await rig.finish()
    }

    @Test("an archive that arrives for a game removed meanwhile leaves no files")
    func archiveOfARemovedGame() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.pipeline)
        let build = try await rig.install()
        await rig.client.gate.trap(.fetch)
        await rig.client.gate.release(.pipeline)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        let deleting = Task { try await rig.installer.delete(rig.title) }
        try await eventually { await rig.state().current == nil }
        await rig.client.gate.release(.fetch)
        try await deleting.value
        try await eventually { rig.chunkFiles().isEmpty && !FileManager.default.fileExists(atPath: build.folder.path) }
        await rig.finish()
    }

    @Test("stopping the installer waits until the download it cancelled no longer writes")
    func stoppingDuringADownload() async throws {
        let rig = try await Rig.make()
        let store = await rig.installer.chunks
        await rig.client.gate.trap(.fetch)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        let stopping = Task {
            await rig.installer.stop()
            return await store.transfers.isEmpty
        }
        try await eventually { await store.transfers.values.allSatisfy(\.isCancelled) }
        await rig.client.gate.release(.fetch)
        #expect(await stopping.value)
        await rig.finish()
    }
}
