import Foundation
import GRDB
import PotooInterface

extension BuildService {
    func nextBuilds() async throws(Reason) -> [String: [NextBuild]] {
        let offers = Dictionary(offers().map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        let builds = try presentBuilds(of: Array(offers.keys))
        let packages = Set(try database.reading { db in try String.fetchAll(db, sql: "SELECT digest FROM source WHERE title IS NOT NULL") })
        var seen: Set<String> = []
        var result: [String: [NextBuild]] = [:]
        for build in builds {
            guard let offer = offers[build.engine], let platform = Platform(rawValue: build.platform),
                  let sources = try? JSONDecoder().decode([Digest].self, from: Data(build.sources.utf8)) else { continue }
            let game = sources.filter { packages.contains($0.rawValue) }
            guard seen.insert("\(build.title) \(build.engine) \(platform.rawValue) \(game)").inserted else { continue }
            let artifact = try Wire.decode(ArtifactManifest.self, from: build.artifact)
            let parts = offer.current == artifact.engineCommit && offer.hasNewerCompiler(than: artifact)
                ? NextBuild.parts(after: artifact, remade: [.code, .shaderLibrary])
                : try await builder(for: artifact.engine).nextParts(after: artifact, at: offer.current)
            guard let parts else { continue }
            result[build.title, default: []].append(NextBuild(engine: artifact.engine, platform: platform, sources: Set(game), parts: parts))
        }
        return result
    }

    func learnFromBuilds() async -> Bool {
        var isNew = false
        for offer in offers() {
            await log.attempt("learn-from-builds") {
                let artifacts = try presentBuilds(of: [offer.id.rawValue]).map { build throws(Reason) in try Wire.decode(ArtifactManifest.self, from: build.artifact) }
                if try await builder(for: offer.id).learn(from: artifacts) { isNew = true }
            }
        }
        return isNew
    }

    private func presentBuilds(of engines: [String]) throws(Reason) -> [BuildRow] {
        try database.reading { db in
            try BuildRow.filter(engines.contains(Column("engine"))).order(Column("finishedAt").desc).fetchAll(db)
        }.filter { FileManager.default.fileExists(atPath: layout.snapshot(named: $0.snapshot).path) }
    }
}
