import Foundation
import GRDB
import PotooInterface

extension BuildService {
    private static let pastBuildsRead = 100

    /// Works out how long each queued build will take. Asking the engine what a build makes again
    /// can run its tools, so this goes on beside the queue, once per job.
    func foretell() {
        guard foretelling == nil else { return }
        foretelling = Task {
            var isNew = false
            while let job = nextUnforetold() {
                let remaining = await forecast(of: job.manifest)?.whole
                foretold.updateValue(remaining, forKey: job.id)
                isNew = isNew || remaining != nil
            }
            foretelling = nil
            if isNew { await publishStatus(force: true) }
        }
    }

    private func nextUnforetold() -> (id: BuildJobID, manifest: BuildManifest)? {
        let open = log.attempt("jobs-to-foretell") {
            try database.reading { db in
                try JobRow.filter(Column("kind") == JobKind.build.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).order(Column("createdAt")).fetchAll(db)
            }
        } ?? []
        foretold = foretold.filter { known in open.contains { $0.id == known.key.rawValue } }
        for job in open where job.state == .queued && !foretold.keys.contains(BuildJobID(job.id)) {
            if let manifest = try? Wire.decode(BuildManifest.self, from: job.manifest) { return (BuildJobID(job.id), manifest) }
        }
        return nil
    }

    func forecast(of manifest: BuildManifest) async -> BuildForecast? {
        let shaders = await shaders(of: manifest)
        return log.attempt("read-past-builds") { try pastBuilds(like: manifest, shaders: shaders) }
    }

    private func shaders(of manifest: BuildManifest) async -> BuildForecast.Shaders {
        guard let last = log.attempt("last-build", { try lastBuild(like: manifest) }) ?? nil else { return .unknown }
        let offer = offers().first { $0.id == manifest.engine }
        guard let parts = try? await nextParts(after: last, at: manifest.engineCommit, of: offer) else { return .unknown }
        return parts.contains { $0.isRemade && $0.chunk.role == .shaderLibrary } ? .remade : .kept
    }

    private func lastBuild(like manifest: BuildManifest) throws(Reason) -> ArtifactManifest? {
        let packages = BuildKeys.packages(of: manifest)
        for build in try presentBuilds(of: [manifest.engine.rawValue]) where build.title == manifest.title.rawValue && build.platform == manifest.target.platform.rawValue {
            guard let sources = try? JSONDecoder().decode(Set<Digest>.self, from: Data(build.sources.utf8)), packages.isSubset(of: sources) else { continue }
            return try Wire.decode(ArtifactManifest.self, from: build.artifact)
        }
        return nil
    }

    private func pastBuilds(like manifest: BuildManifest, shaders: BuildForecast.Shaders) throws(Reason) -> BuildForecast {
        let engine = try builder(for: manifest.engine)
        let jobs = try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("state") == JobState.built.rawValue).order(Column("finishedAt").desc).fetchAll(db)
        }.filter { job in
            guard let built = try? Wire.decode(BuildManifest.self, from: job.manifest) else { return false }
            return built.engine == manifest.engine && built.target.platform == manifest.target.platform
        }.prefix(Self.pastBuildsRead)
        let steps = try database.reading { db in
            try StepRow.filter(jobs.map(\.id).contains(Column("job"))).order(Column("idx")).fetchAll(db)
        }
        let taken = Dictionary(grouping: steps, by: \.job)
        let past = jobs.compactMap { job -> BuildForecast.Past? in
            guard let built = try? Wire.decode(BuildManifest.self, from: job.manifest), let steps = taken[job.id] else { return nil }
            return BuildForecast.Past(title: built.title, steps: steps.map { BuildForecast.Step($0.name, $0.elapsedSeconds, makesShaders: engine.makesShaders(in: $0.name)) })
        }
        return BuildForecast(title: manifest.title, past: past, shaders: shaders)
    }
}
