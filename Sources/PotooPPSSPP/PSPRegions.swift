import Foundation
import PotooInterface
import PotooPSP

/// Which discs are one game sold in several regions, as the engine knows it. They play together.
struct PSPRegions {
    static let file = "pairs.json"

    private let group: [String: String]

    /// `engine` holds the engine's assets. Nil for an engine that doesn't say.
    init?(in engine: URL) {
        let file = engine.appendingPathComponent(PSPGame.assets).appendingPathComponent(Self.file)
        guard let said = FileManager.default.contents(atPath: file.path), let group = try? JSONDecoder().decode([String: String].self, from: said) else { return nil }
        self.group = group
    }

    /// Each region counts its discs' versions for itself, so of those only an update's is compared.
    func sharedPlay(of build: InstalledBuild) -> SharedPlay? {
        guard let disc = PSPCode.disc(of: build.title), let id = group[disc] ?? (group.values.contains(disc) ? disc : nil) else { return nil }
        let isUpdated = FileManager.default.fileExists(atPath: build.folder.appendingPathComponent(PSPGame.update).path)
        return SharedPlay(ids: ["PSP-\(id)"], version: isUpdated ? build.artifact.gameBuild.rawValue.split(separator: "-").last.map(String.init) : "disc")
    }
}
