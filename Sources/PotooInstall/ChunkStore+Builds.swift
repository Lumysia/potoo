import Foundation
import PotooInterface

extension ChunkStore {
    func place(_ build: InstallRecord.Build) async throws(Reason) {
        let request = build.request
        let staged = InstalledBuild(
            request: request,
            artifact: build.artifact,
            files: Dictionary(uniqueKeysWithValues: build.chunks(for: device).map { ($0.digest, folder.chunk($0.digest)) }),
            folder: folder.placing(request),
            joined: build.joined(for: device)
        )
        try await placements.take(request) { () async throws(Reason) in
            placing.insert(request)
            defer { placing.remove(request) }
            try? FileManager.default.removeItem(at: staged.folder)
            try folder.seal(staged.files.values)
            try await engines.runtime(for: staged).place(staged)
            guard await !engines.buildsInUse().contains(request) else {
                try? FileManager.default.removeItem(at: staged.folder)
                throw .busy
            }
            try folder.keepBuild(request)
            epoch += 1
        }
    }

    /// If files joined the store since `read`, `protected` may miss them, so nothing is deleted.
    /// What only work in flight needed is owed another cleanup once it ends.
    func collect(keeping protected: InstallFolder.Protected, asOf read: Int) async -> Bool {
        guard epoch == read else { return false }
        var protected = protected
        let working = Set(transfers.keys).union(reservations.values.flatMap(\.digests))
        owesCleanup = !working.isSubset(of: protected.digests) || !placing.isSubset(of: protected.requests)
        protected.digests.formUnion(working)
        protected.requests.formUnion(placing)
        let removed = folder.collect(keeping: protected)
        if !removed.isEmpty { await client.letGo(removed) }
        return true
    }
}
