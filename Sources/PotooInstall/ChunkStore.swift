import Foundation
import PotooInterface

/// Space promised to one piece of work until it ends, and the chunks it will fetch, in order.
/// What it takes shrinks as the chunks counted as its own arrive.
struct Reservation: Sendable {
    var layout: Int64
    var own: [Chunk]
    var chunks: [Chunk]

    var digests: Set<Digest> { Set(chunks.map(\.digest)) }
}

/// The installer's chunks and build folders and every piece of work that writes them: space
/// promised, chunks fetched once however many games wait for them, builds laid out, and files
/// nothing refers to collected without taking what is still being written.
actor ChunkStore {
    let folder: InstallFolder
    let device: DeviceInfo
    let storage: any AppStorage
    let client: any BuildServiceClient
    let engines: EngineRegistry
    let thisMacChunks: (any ThisMacChunks)?
    let board: PreparationBoard
    let now: @Sendable () -> Date
    let announceCableWants: (@Sendable () -> Void)?
    let log = Log("install")

    private(set) var reservations: [String: Reservation] = [:]
    private(set) var transfers: [Digest: Task<Void, any Error>] = [:]
    private var waiters: [Digest: Set<UUID>] = [:]
    var cableFrom: [Digest: Int64] = [:]
    let placements = Turns<BuildRequestID>()
    var placing: Set<BuildRequestID> = []
    /// Moves whenever files join the store, so a cleanup that read the records before then
    /// reads them again.
    var epoch = 0
    /// Whether a cleanup left files only because work in flight still used them.
    var owesCleanup = false
    /// Fires when work ended that an earlier cleanup had to spare files for.
    nonisolated let cleanupsDue: AsyncStream<Void>
    private let cleanupDue: AsyncStream<Void>.Continuation

    init(folder: InstallFolder, device: DeviceInfo, storage: any AppStorage, client: any BuildServiceClient, engines: EngineRegistry, thisMacChunks: (any ThisMacChunks)?, board: PreparationBoard, now: @escaping @Sendable () -> Date, announceCableWants: (@Sendable () -> Void)?) {
        self.folder = folder
        self.device = device
        self.storage = storage
        self.client = client
        self.engines = engines
        self.thisMacChunks = thisMacChunks
        self.board = board
        self.now = now
        self.announceCableWants = announceCableWants
        (cleanupsDue, cleanupDue) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func stop() {
        for transfer in transfers.values { transfer.cancel() }
    }

    /// Refuses work that wouldn't fit next to everything already promised, saying how much it
    /// needs and how much there is; otherwise promises it the space. What a
    /// partial download already holds is no longer free, so only the rest of a chunk counts; one
    /// another piece of work already fetches is counted once, by that work; one the host on this Mac holds is linked and takes nothing.
    private func admit(_ key: String, missing: [Chunk], from host: PersonID, layout: Int64) async throws(Reason) {
        let free = try await storage.availableBytes(in: .installs)
        let linked = await linkable(missing, from: host)
        let others = reservations.filter { $0.key != key }.values
        let claimed = others.reduce(into: Set<Digest>()) { $0.formUnion($1.digests) }
        let own = Reservation(layout: layout, own: missing.filter { !claimed.contains($0.digest) && linked[$0.digest] == nil }, chunks: missing)
        let needed = remaining(own) + FreeSpace.reserve
        let available = free - others.reduce(0) { $0 + remaining($1) }
        guard needed <= available else {
            throw Reason.notEnoughSpace(needed: needed, available: available, volume: folder.volumeName)
        }
        reservations[key] = own
        wantsChanged()
    }

    /// What a promise still takes from the free space.
    private func remaining(_ reservation: Reservation) -> Int64 {
        reservation.own.reduce(reservation.layout) { $0 + folder.missingBytes(of: $1) }
    }

    /// Ends the promise `admit` made to a piece of work.
    private func release(_ key: String) {
        reservations[key] = nil
        wantsChanged()
        workEnded()
    }

    /// Runs `work` with the space it needs promised to it until it ends.
    nonisolated func holding(_ key: String, missing: [Chunk], from host: PersonID, layout: Int64, _ work: () async throws(Reason) -> Void) async throws(Reason) {
        try await admit(key, missing: missing, from: host, layout: layout)
        do throws(Reason) {
            try await work()
        } catch {
            await release(key)
            throw error
        }
        await release(key)
    }

    /// Makes sure a chunk is in the store. One transfer runs per digest: a second caller waits for
    /// the first instead of writing the same download, and a transfer stops only when nobody
    /// waits for it any more. A caller who finds one being stopped waits for its end, since it
    /// still writes the same download, and starts anew.
    func obtain(_ chunk: Chunk, from host: PersonID, for request: BuildRequestID) async throws(Reason) {
        let digest = chunk.digest
        while let stopping = transfers[digest], stopping.isCancelled {
            _ = await stopping.result
        }
        guard !folder.has(digest) else { return }
        let transfer = transfers[digest] ?? startTransfer(chunk, from: host, for: request)
        let waiter = UUID()
        waiters[digest, default: []].insert(waiter)
        let result = await withTaskCancellationHandler {
            await transfer.result
        } onCancel: {
            Task { await self.abandon(digest, waiter) }
        }
        waiters[digest]?.remove(waiter)
        if case .failure(let error) = result {
            throw Reason(error)
        }
    }

    private func startTransfer(_ chunk: Chunk, from host: PersonID, for request: BuildRequestID) -> Task<Void, any Error> {
        let digest = chunk.digest
        let task = Task<Void, any Error> {
            defer { self.endTransfer(digest) }
            if await !self.handOver(chunk, from: host) {
                let destination = try self.folder.startDownload(digest)
                try await self.fetch(chunk, of: request, to: destination)
                guard try await self.client.verify(chunk, at: destination) else {
                    self.folder.removeDownload(digest)
                    throw Reason.damagedFile
                }
            }
            try self.folder.keep(digest)
            self.epoch += 1
        }
        transfers[digest] = task
        return task
    }

    /// Fetches a chunk and returns once every progress it reported, in order, was taken in.
    private func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL) async throws(Reason) {
        let (reports, report) = AsyncStream.makeStream(of: TransferProgress.self)
        let following = Task {
            for await progress in reports { take(chunk.digest, progress) }
        }
        var failure: Reason?
        do throws(Reason) {
            try await client.fetch(chunk, of: request, to: destination) { report.yield($0) }
        } catch {
            failure = error
        }
        report.finish()
        await following.value
        if let failure { throw failure }
    }

    private func endTransfer(_ digest: Digest) {
        transfers[digest] = nil
        waiters[digest] = nil
        cableFrom[digest] = nil
        wantsChanged()
        workEnded()
    }

    private func workEnded() {
        guard owesCleanup else { return }
        owesCleanup = false
        cleanupDue.yield()
    }

    private func abandon(_ digest: Digest, _ waiter: UUID) {
        waiters[digest]?.remove(waiter)
        if waiters[digest]?.isEmpty == true {
            transfers[digest]?.cancel()
        }
    }

    func take(_ digest: Digest, _ progress: TransferProgress) {
        heldFromStart(digest, progress)
        board.moved(digest, progress, at: now())
    }
}
