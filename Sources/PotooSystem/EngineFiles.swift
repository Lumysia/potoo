import Foundation
import PotooInterface

/// What a build host fetched of its engines. It lies in the host's home, so an engine that is
/// ready stays ready whichever folder builds go to.
public struct EngineFiles: Sendable {
    /// The files of each engine by the names they have in the folder; those of one belong together.
    static let items = [["nxnative", "engines", "engines-removed", "nxnative-shaders.json"], ["macnative"], ["s2arm"], ["ppsspp"]]
    private static let clones = [(repository: "nxnative/repository", versions: ["engines", "engines-removed"]), (repository: "macnative/repository", versions: ["macnative/engines"])]

    public let folder: URL
    private let home: URL

    public init(home: URL) {
        self.home = home
        folder = EngineFolder.files(in: home)
    }

    /// Moves in what an earlier Potoo kept in the builds folders, and removes what is left there.
    /// Only where a host has worked. Of an engine that is in several folders, the fullest copy is
    /// the one whose fetch got furthest. Cut short, it starts again from what was there.
    public func takeIn(from builds: [URL]) throws(Reason) {
        let found = builds.filter(HostData.hasWorked).map { root in (root: root, items: Self.items.map { $0.filter { GamesFolder.exists(root.appending(path: $0)) } }) }
        guard found.contains(where: { $0.items.contains { !$0.isEmpty } }) else { return }
        let taking = home.appending(path: "\(folder.lastPathComponent).taking", directoryHint: .isDirectory)
        try GamesFolder.remove(taking)
        if !GamesFolder.exists(folder) {
            do {
                try FileManager.default.createDirectory(at: taking, withIntermediateDirectories: true)
                for engine in Self.items.indices {
                    let copies = found.map { copy in copy.items[engine].map { copy.root.appending(path: $0) } }
                    guard let fullest = copies.max(by: { Self.size(of: $0) < Self.size(of: $1) }) else { continue }
                    for item in fullest { try FileManager.default.copyItem(at: item, to: taking.appending(path: item.lastPathComponent)) }
                }
                try joinClones(in: taking)
                try FileManager.default.moveItem(at: taking, to: folder)
            } catch {
                try? GamesFolder.remove(taking)
                throw Reason(error)
            }
        }
        for copy in found {
            for item in copy.items.joined() { try GamesFolder.remove(copy.root.appending(path: item)) }
        }
    }

    /// A git clone and the versions checked out from it know each other by their whole paths.
    private func joinClones(in taking: URL) throws {
        for clone in Self.clones {
            for versions in clone.versions {
                for version in (try? FileManager.default.contentsOfDirectory(atPath: taking.appending(path: versions).path)) ?? [] {
                    let link = taking.appending(path: "\(versions)/\(version)/.git")
                    guard let text = try? String(contentsOf: link, encoding: .utf8) else { continue }
                    let record = ".git/worktrees/" + (text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).lastPathComponent
                    let back = taking.appending(path: "\(clone.repository)/\(record)/gitdir")
                    guard GamesFolder.exists(back) else { continue }
                    try Data("gitdir: \(folder.path)/\(clone.repository)/\(record)\n".utf8).write(to: link)
                    try Data("\(folder.path)/\(versions)/\(version)/.git\n".utf8).write(to: back)
                }
            }
        }
    }

    private static func size(of items: [URL]) -> Int64 {
        items.reduce(0) { $0 + ((try? FolderCopy.size(of: $1)) ?? 0) }
    }
}
