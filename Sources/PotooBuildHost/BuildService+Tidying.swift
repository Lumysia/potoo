import Foundation
import GRDB
import PotooInterface

extension BuildService {
    static let downloadTime: TimeInterval = 7 * 24 * 3600

    func askToTidy() {
        isUntidy = true
        startWorker()
    }

    func tidy() async {
        await log.attempt("tidy-builds") { try await removeSpareBuilds() }
        for engine in engines where engine.isSettled {
            for commit in spareVersions(of: engine) {
                await log.attempt("tidy-engine") {
                    try await engine.setup.builder.remove(commit)
                    log.note("engine=\(engine.id.rawValue) commit=\(commit) phase=spare-engine-removed")
                }
            }
        }
    }

    private func removeSpareBuilds() async throws(Reason) {
        while let build = try spareBuild() {
            guard !stopping, paused == nil else {
                isUntidy = true
                return
            }
            try await delete(build: Digest(build.buildKey))
            log.note("title=\(build.title) platform=\(build.platform) engine=\(build.engineCommit) phase=spare-build-removed")
            activityChanged.yield()
        }
        for folder in try spareJobFolders() { try await Self.remove(folder) }
    }

    @concurrent
    static func remove(_ folder: URL) async throws(Reason) {
        try FileCloner.remove(folder)
    }

    private func spareBuild() throws(Reason) -> BuildRow? {
        let current = Dictionary(uniqueKeysWithValues: engines.compactMap { engine in engine.current.map { (engine.id.rawValue, $0) } })
        return try database.reading { db in
            let held = Dictionary(grouping: try HeldRow.fetchAll(db), by: \.device).mapValues { Set($0.map(\.digest)) }
            let lines = Dictionary(grouping: try BuildRow.fetchAll(db), by: \.line)
            let needed = try Self.buildsOfOpenJobs(db).union(Self.unfinishedDownloads(db, of: lines, held: held))
            var spare: [BuildRow] = []
            for builds in lines.values {
                let newestFirst = builds.sorted { ($0.engineCommit == current[$0.engine] ? 1 : 0, $0.finishedAt) > ($1.engineCommit == current[$1.engine] ? 1 : 0, $1.finishedAt) }
                var seen: Set<String> = []
                for build in newestFirst {
                    let isFirst = seen.isEmpty
                    let isNewestOfItsFiles = seen.insert(build.sources).inserted
                    if isFirst || needed.contains(build.buildKey) { continue }
                    if isNewestOfItsFiles, try held.values.contains(where: { try Self.isWhole(build, in: $0) }) { continue }
                    spare.append(build)
                }
            }
            return spare.min { $0.finishedAt < $1.finishedAt }
        }
    }

    private static func isWhole(_ build: BuildRow, in held: Set<String>) throws -> Bool {
        try stored(ArtifactManifest.self, build.artifact).chunks.allSatisfy { $0.variant != nil || held.contains($0.digest.rawValue) }
    }

    private static func buildsOfOpenJobs(_ db: Database) throws -> Set<String> {
        Set(try JobRow.filter([JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).fetchAll(db).compactMap(\.buildKey))
    }

    private static func unfinishedDownloads(_ db: Database, of lines: [BuildLine: [BuildRow]], held: [String: Set<String>]) throws -> Set<String> {
        var asked: Set<[String]> = [], unfinished: Set<String> = []
        for request in try RequestRow.filter(Column("build") != nil && Column("receivedAt") > Date(timeIntervalSinceNow: -downloadTime)).order(Column("receivedAt").desc).fetchAll(db) {
            guard let key = request.build, let build = try BuildRow.fetchOne(db, key: key) else { continue }
            let device = try stored(DeviceInfo.self, request.device)
            guard asked.insert([device.id.rawValue, build.title]).inserted else { continue }
            var files = Set(try stored(ArtifactManifest.self, build.artifact).chunks(for: device).map(\.digest.rawValue))
            for job in try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("buildKey") == key && Column("architecture") == device.gpuArchitecture).fetchAll(db) {
                guard let archive = try PipelineRow.fetchOne(db, key: job.manifestDigest) else { continue }
                files.insert(try stored(Chunk.self, archive.chunk).digest.rawValue)
            }
            let has = held[device.id.rawValue] ?? []
            let hasNewer = try lines[build.line]?.contains { try $0.finishedAt > build.finishedAt && isWhole($0, in: has) } ?? false
            if !hasNewer, !files.isSubset(of: has) { unfinished.insert(key) }
        }
        return unfinished
    }

    private func spareJobFolders() throws(Reason) -> [URL] {
        try database.reading { db in
            let builds = try BuildRow.fetchAll(db)
            let keys = Set(builds.map(\.buildKey))
            let newest = Dictionary(builds.map { ($0.line, $0.finishedAt) }, uniquingKeysWith: max)
            return try JobRow.filter([JobState.failed.rawValue, JobState.cancelled.rawValue].contains(Column("state"))).fetchAll(db).filter { job in
                switch job.kind {
                case .build: try newest[BuildLine(Self.stored(BuildManifest.self, job.manifest))].map { $0 > job.finishedAt ?? job.createdAt } ?? false
                case .pipelines: job.buildKey.map { !keys.contains($0) } ?? true
                }
            }.map { layout.job(BuildJobID($0.id)) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    private func spareVersions(of engine: HostedEngine) -> [String] {
        let jobs = log.attempt("read-jobs") {
            try database.reading { db in
                try JobRow.fetchAll(db).map { (isOpen: $0.state.isOpen, manifest: try Self.stored(BuildManifest.self, $0.manifest)) }
            }
        }
        guard let ours = jobs?.filter({ $0.manifest.engine == engine.id }) else { return [] }
        let needed = Set(engine.versions.map(\.commit) + ours.filter(\.isOpen).map(\.manifest.engineCommit))
        let known = Set(engine.setup.versions.map(\.commit) + ours.map(\.manifest.engineCommit))
        return known.subtracting(needed).filter(engine.setup.builder.isReady).sorted()
    }
}

struct BuildLine: Hashable {
    var title: String
    var engine: String
    var platform: String
}

extension BuildLine {
    init(_ manifest: BuildManifest) {
        self.init(title: manifest.title.rawValue, engine: manifest.engine.rawValue, platform: manifest.target.platform.rawValue)
    }
}

extension BuildRow {
    var line: BuildLine { BuildLine(title: title, engine: engine, platform: platform) }
}
