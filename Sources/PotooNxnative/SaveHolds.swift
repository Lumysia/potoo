import Foundation
import PotooInterface

/// The paths mods have asked to hold the save over, kept beside the storage card they are on, so
/// that turning a mod off partway leaves the save held.
struct SaveHolds {
    let card: URL

    private var record: URL { card.deletingLastPathComponent().appendingPathComponent("\(card.lastPathComponent)-holds.json") }

    private var paths: [String] {
        guard let data = try? Data(contentsOf: record) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    func add(_ new: [String]) throws(Reason) {
        let known = paths
        let added = new.filter { !known.contains($0) }
        guard !added.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
            try JSONEncoder().encode(known + added).write(to: record, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    var isHolding: Bool {
        paths.contains { path in
            guard path.hasSuffix("/*") else { return FileManager.default.fileExists(atPath: card.appendingPathComponent(path).path) }
            let folder = card.appendingPathComponent(String(path.dropLast(2)))
            let held = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return held.contains { !$0.hasPrefix(".") }
        }
    }
}
