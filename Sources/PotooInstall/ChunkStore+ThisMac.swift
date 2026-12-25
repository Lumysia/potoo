import Foundation
import PotooInterface

extension ChunkStore {
    func linkable(_ chunks: [Chunk], from host: PersonRef) async -> [Digest: URL] {
        guard let thisMacChunks else { return [:] }
        return await thisMacChunks.storedFiles(of: chunks, from: host).filter { folder.canLink($0.value) }
    }

    func handOver(_ chunk: Chunk, from host: PersonRef, for request: BuildRequestID) async -> Bool {
        let digest = chunk.digest
        guard let file = await linkable([chunk], from: host)[digest] else { return false }
        do throws(Reason) {
            try folder.fillDownload(of: digest, withLinkTo: file)
            guard try await client.verify(chunk, of: request, at: folder.download(digest)) else {
                folder.removeDownload(digest)
                log.problem("chunk=\(digest.rawValue) phase=handover-damaged")
                return false
            }
        } catch {
            folder.removeDownload(digest)
            log.problem("chunk=\(digest.rawValue) phase=handover-failed reason=\(error.logged)")
            return false
        }
        take(digest, TransferProgress(reused: chunk.size, toDownload: 0))
        return true
    }

    /// Chunks are swapped in whole, one at a time, so an app that quits halfway leaves each as it
    /// was or linked.
    func shareWithThisMac(_ builds: [InstallRecord.Build]) async {
        guard thisMacChunks != nil else { return }
        for build in builds {
            let chunks = build.chunks(for: device).filter { folder.has($0.digest) }
            let files = await linkable(chunks, from: build.host)
            for chunk in chunks {
                guard let file = files[chunk.digest], !folder.isShared(chunk.digest, with: file) else { continue }
                guard await waitForNoSession() else { return }
                guard isIdle(chunk.digest) else { continue }
                do throws(Reason) {
                    try folder.fillDownload(of: chunk.digest, withLinkTo: file)
                    guard try await client.verify(chunk, of: build.request, at: folder.download(chunk.digest)), isIdle(chunk.digest) else {
                        folder.removeDownload(chunk.digest)
                        continue
                    }
                    try folder.swapIn(chunk.digest)
                    epoch += 1
                    await client.hold(chunk, of: build.request, at: folder.chunk(chunk.digest))
                    log.note("chunk=\(chunk.digest.rawValue) phase=shared-with-host")
                } catch {
                    folder.removeDownload(chunk.digest)
                    log.problem("chunk=\(chunk.digest.rawValue) phase=share-failed reason=\(error.logged)")
                }
            }
        }
    }

    private func waitForNoSession() async -> Bool {
        while !(await engines.buildsInUse()).isEmpty {
            do { try await Task.sleep(for: .seconds(30)) } catch { return false }
        }
        return !Task.isCancelled
    }

    private func isIdle(_ digest: Digest) -> Bool {
        transfers[digest] == nil && !reservations.values.contains { $0.digests.contains(digest) }
    }

    func sharedWithThisMac(_ builds: [InstallRecord.Build]) async -> Set<Digest> {
        var shared: Set<Digest> = []
        for build in builds {
            let chunks = build.chunks(for: device).filter { folder.has($0.digest) }
            let files = await thisMacChunks?.storedFiles(of: chunks, from: build.host) ?? [:]
            shared.formUnion(files.filter { folder.isShared($0.key, with: $0.value) }.keys)
        }
        return shared
    }
}
