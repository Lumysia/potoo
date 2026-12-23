import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// What each game's next build at the offered engine will be made of, by title: one per
    /// platform and set of game files this host has built. It is worked out from the newest
    /// finished build whose folder is still here, since that is the folder a build starts from
    /// (`nearestWorkFolder`); without one everything is made anew and nothing can be said.
    func nextBuilds() async throws(Reason) -> [String: [NextBuild]] {
        let builds = try database.reading { db in
            try BuildRow.filter(Column("engine") == offer.engine.rawValue).order(Column("finishedAt").desc).fetchAll(db)
        }.filter { FileManager.default.fileExists(atPath: layout.snapshot(named: $0.snapshot).path) }
        let packages = Set(try database.reading { db in try String.fetchAll(db, sql: "SELECT digest FROM source WHERE title IS NOT NULL") })
        var seen: Set<String> = []
        var result: [String: [NextBuild]] = [:]
        for build in builds {
            guard let platform = Platform(rawValue: build.platform),
                  let sources = try? JSONDecoder().decode([Digest].self, from: Data(build.sources.utf8)) else { continue }
            let game = sources.filter { packages.contains($0.rawValue) }
            guard seen.insert("\(build.title) \(platform.rawValue) \(game)").inserted else { continue }
            let artifact = try Wire.decode(ArtifactManifest.self, from: build.artifact)
            guard let remade = await engine.remadeParts(of: artifact, at: offer.engineCommit) else { continue }
            result[build.title, default: []].append(NextBuild(after: artifact, platform: platform, sources: Set(game), remade: remade))
        }
        return result
    }
}
