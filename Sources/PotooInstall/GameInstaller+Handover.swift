import Foundation
import PotooInterface

extension GameInstaller {
    /// The files of the host this Mac runs that this device's store can link in place of fetching
    /// the chunks: the host holds them whole and they are on the store's volume.
    func linkable(_ chunks: [Chunk], from host: PersonID) async -> [Digest: URL] {
        guard let thisMacChunks else { return [:] }
        return await thisMacChunks.storedFiles(of: chunks, from: host).filter { folder.canLink($0.value) }
    }

    /// Fills a chunk's download from the host's file on this Mac and checks it as a fetch is
    /// checked. Any failure leaves nothing behind and the chunk is fetched.
    func handOver(_ chunk: Chunk, from host: PersonID) async -> Bool {
        let digest = chunk.digest
        guard let file = await linkable([chunk], from: host)[digest] else { return false }
        do throws(Reason) {
            try folder.fillDownload(of: digest, withLinkTo: file)
            guard try await client.verify(chunk, at: folder.download(digest)) else {
                folder.removeDownload(digest)
                log.problem("chunk=\(digest.rawValue) phase=handover-damaged")
                return false
            }
        } catch {
            folder.removeDownload(digest)
            log.problem("chunk=\(digest.rawValue) phase=handover-failed reason=\(error.logged)")
            return false
        }
        progressed(digest, TransferProgress(reused: chunk.size, toDownload: 0))
        return true
    }

    /// Replaces stored chunks that are copies of what the host on this Mac holds by links to its
    /// files, so each is on the disk once, while no session runs a game and never a chunk being
    /// fetched. Each is checked as a download is, one at a time, and swapped in whole, so an app
    /// that quits halfway leaves every chunk either as it was or linked; the next start goes on.
    /// Builds laid out from the replaced files are laid out again by `relink`.
    func shareWithThisMac() async {
        guard thisMacChunks != nil, let records = try? await transact({ db in try InstallTables.records(db) }) else { return }
        for build in records.flatMap(\.builds) {
            let chunks = build.chunks(for: device).filter { folder.has($0.digest) }
            let files = await linkable(chunks, from: build.host)
            for chunk in chunks {
                guard let file = files[chunk.digest], !folder.isShared(chunk.digest, with: file) else { continue }
                guard await waitForNoSession() else { return }
                guard isIdle(chunk.digest) else { continue }
                do throws(Reason) {
                    try folder.fillDownload(of: chunk.digest, withLinkTo: file)
                    guard try await client.verify(chunk, at: folder.download(chunk.digest)), isIdle(chunk.digest) else {
                        folder.removeDownload(chunk.digest)
                        continue
                    }
                    try folder.swapIn(chunk.digest)
                    filesEpoch += 1
                    log.note("chunk=\(chunk.digest.rawValue) phase=shared-with-host")
                } catch {
                    folder.removeDownload(chunk.digest)
                    log.problem("chunk=\(chunk.digest.rawValue) phase=share-failed reason=\(error.logged)")
                }
            }
        }
    }

    private func waitForNoSession() async -> Bool {
        while !(await buildsInUse()).isEmpty {
            do { try await Task.sleep(for: .seconds(30)) } catch { return false }
        }
        return !Task.isCancelled
    }

    private func isIdle(_ digest: Digest) -> Bool {
        transfers[digest] == nil && !reservations.values.contains { $0.digests.contains(digest) }
    }

    /// The chunks of these builds that the host on this Mac holds as the same file: freeing
    /// them frees no space.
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
