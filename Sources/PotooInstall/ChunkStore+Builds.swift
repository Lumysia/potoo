import Foundation
import PotooInterface

extension ChunkStore {
    /// Has the engine runtime lay a build out in a staging folder, then moves it into place over
    /// any older layout of the same build. The runtime links stored chunks into the layout, so
    /// they are made read-only first. A session that began meanwhile keeps the layout it runs
    /// from: placing throws `busy` and leaves it as it is.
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

    /// Deletes every file `protected` and the work in flight don't need, unless files joined the
    /// store since `read`, when `protected` may miss them; says whether it did. What only that
    /// work needed is owed another cleanup once it ends.
    func collect(keeping protected: InstallFolder.Protected, asOf read: Int) -> Bool {
        guard epoch == read else { return false }
        var protected = protected
        let working = Set(transfers.keys).union(reservations.values.flatMap(\.digests))
        owesCleanup = !working.isSubset(of: protected.digests) || !placing.isSubset(of: protected.requests)
        protected.digests.formUnion(working)
        protected.requests.formUnion(placing)
        folder.collect(keeping: protected)
        return true
    }
}
