import Foundation
@testable import PotooCable
import PotooBuildHost
import PotooInterface
import Synchronization
import Testing

struct CablePusherTests {
    @Test
    func wantedChunksTheHostHoldsAreWrittenInOrderFromWhereTheDeviceHoldsEveryByte() async throws {
        let rig = try Rig()
        let first = try rig.chunk(count: 300, seed: 1)
        let second = try rig.chunk(count: 200, seed: 2)
        let device = FakeCableDevice()
        let missing = Digest(rawValue: String(repeating: "c", count: 64))
        device.wants([want(missing, 100, from: 0), want(first.digest, 300, from: 120), want(second.digest, 200, from: 0)])
        device.put(Data(first.bytes[120..<150]), at: part(first.digest), offset: 120)
        try await rig.pusher.pushWanted(to: device)
        let written = try #require(device.file(whole(first.digest)))
        #expect(written[150...] == first.bytes[150...])
        #expect(written[..<120].allSatisfy { $0 == 0 })
        #expect(device.file(whole(second.digest)) == second.bytes)
        #expect(device.file(part(missing)) == nil)
        #expect(device.firstOffsets == [part(first.digest): 150, part(second.digest): 0])
    }

    @Test
    func aChunkTheDeviceStopsWantingIsLeftWhereTheCableStopped() async throws {
        let rig = try Rig()
        let chunk = try rig.chunk(count: 400, seed: 3)
        let device = FakeCableDevice()
        device.wants([want(chunk.digest, 400, from: 0)])
        device.afterWrite = { written in written >= 100 ? [] : nil }
        try await rig.pusher.pushWanted(to: device)
        #expect(device.file(whole(chunk.digest)) == nil)
        #expect(device.file(part(chunk.digest))?.count == 100)
    }

    @Test
    func aDeviceIsServedAgainWhenItsListChangesUntilItLeaves() async throws {
        let rig = try Rig()
        let chunk = try rig.chunk(count: 100, seed: 4)
        let device = FakeCableDevice()
        let serving = Task { await rig.pusher.serve(device) }
        try await until { device.reads > 0 }
        device.wants([want(chunk.digest, 100, from: 0)])
        device.changed()
        try await until { device.file(whole(chunk.digest)) != nil }
        device.leave()
        await serving.value
        #expect(device.file(whole(chunk.digest)) == chunk.bytes)
    }

    @Test
    func aListThatCannotBeReadIsToldApartFromAFailingCable() async throws {
        let rig = try Rig()
        let device = FakeCableDevice()
        device.put(Data("not a list".utf8), at: CablePusher.path(CableWantList.fileName), offset: 0)
        await #expect(throws: Reason.malformed.with(["list-bytes": "10"])) { try await rig.pusher.pushWanted(to: device) }
    }

    private func want(_ digest: Digest, _ size: Int64, from: Int64) -> CableWantList.Want {
        CableWantList.Want(digest: digest, size: size, folder: "partial/" + digest.rawValue, from: from)
    }

    private func part(_ digest: Digest) -> String {
        CablePusher.path("partial/\(digest.rawValue)/\(CableWantList.partName)")
    }

    private func whole(_ digest: Digest) -> String {
        CablePusher.path("partial/\(digest.rawValue)/\(CableWantList.wholeName)")
    }

    private func until(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

/// A host whose chunks are offered under Burrow file ids, which differ from the SHA-256 digests
/// its store files them by, as on a real host.
private struct Rig {
    let folder = FileManager.default.temporaryDirectory.appending(path: "cable-store-\(UUID())")
    let pusher: CablePusher
    let store: ContentStore
    let offered = Offered()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ContentStore(folder: folder.appending(path: "chunks"))
        self.store = store
        pusher = CablePusher(piece: 50, recheck: 100) { [offered] fileID in
            guard let stored = offered.ids.withLock({ $0[fileID] }) else { return nil }
            return try? store.url(of: stored)
        }
    }

    func chunk(count: Int, seed: UInt8) throws -> (digest: Digest, bytes: Data) {
        let bytes = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(seed)) })
        let file = folder.appending(path: "in-\(seed)")
        try bytes.write(to: file)
        let stored = try store.add(file)
        let fileID = Digest(rawValue: "file\(seed)burrow")
        offered.ids.withLock { $0[fileID] = stored }
        return (fileID, bytes)
    }
}

private final class Offered: Sendable {
    let ids = Mutex<[Digest: Digest]>([:])
}

final class FakeCableDevice: CableDevice {
    private struct State {
        var files: [String: Data] = [:]
        var firstOffsets: [String: Int64] = [:]
        var written = 0
        var reads = 0
        var afterWrite: (@Sendable (Int) -> [CableWantList.Want]?)?
    }

    private let state = Mutex(State())
    private let stream = AsyncStream.makeStream(of: Void.self)
    let name = "fake"

    var reads: Int { state.withLock { $0.reads } }
    var firstOffsets: [String: Int64] { state.withLock { $0.firstOffsets } }
    var afterWrite: (@Sendable (Int) -> [CableWantList.Want]?)? {
        get { state.withLock { $0.afterWrite } }
        set { state.withLock { $0.afterWrite = newValue } }
    }

    func file(_ path: String) -> Data? { state.withLock { $0.files[path] } }

    func wants(_ wants: [CableWantList.Want]) {
        let data = try! JSONEncoder().encode(CableWantList(wants: wants))
        state.withLock { $0.files[CablePusher.path(CableWantList.fileName)] = data }
    }

    func put(_ data: Data, at path: String, offset: Int64) {
        state.withLock { Self.place(data, at: offset, in: &$0.files[path, default: Data()]) }
    }

    func changed() { stream.continuation.yield() }
    func leave() { stream.continuation.finish() }

    func read(_ path: String) async throws(Reason) -> Data? {
        state.withLock {
            $0.reads += 1
            return $0.files[path]
        }
    }

    func size(of path: String) async throws(Reason) -> Int64? {
        state.withLock { $0.files[path].map { Int64($0.count) } }
    }

    func makeFolder(_ path: String) async throws(Reason) {}

    func write(_ data: Data, to path: String, at offset: Int64) async throws(Reason) {
        let wants = state.withLock { state -> [CableWantList.Want]? in
            if state.firstOffsets[path] == nil { state.firstOffsets[path] = offset }
            Self.place(data, at: offset, in: &state.files[path, default: Data()])
            state.written += data.count
            return state.afterWrite?(state.written)
        }
        if let wants { self.wants(wants) }
    }

    func rename(_ path: String, to destination: String) async throws(Reason) {
        state.withLock { $0.files[destination] = $0.files.removeValue(forKey: path) }
    }

    func changes() -> AsyncStream<Void> { stream.stream }

    private static func place(_ data: Data, at offset: Int64, in file: inout Data) {
        let end = Int(offset) + data.count
        if file.count < end { file.append(Data(count: end - file.count)) }
        file.replaceSubrange(Int(offset)..<end, with: data)
    }
}
