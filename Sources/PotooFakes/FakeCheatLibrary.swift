import Foundation
import PotooInterface

/// Cheats held in memory. `source` is what a fetch finds for each game: names per build.
public actor FakeCheatLibrary: CheatLibrary {
    public var source: [TitleID: [GameBuildID: [String]]]
    public var isOffline = false
    public private(set) var fetches = 0
    private var stored: [TitleID: [GameBuildID: [String]]] = [:]
    private var on: [TitleID: [GameBuildID: Set<String>]] = [:]
    private var checked: [TitleID: Date] = [:]
    private let folder: URL

    public init(source: [TitleID: [GameBuildID: [String]]] = [:], folder: URL = URL(fileURLWithPath: "/fake/cheats", isDirectory: true)) {
        self.source = source
        self.folder = folder
    }

    public func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    public func cheats(of title: TitleID, build: GameBuildID) async -> CheatList {
        let chosen = on[title]?[build] ?? []
        return CheatList(cheats: (stored[title]?[build] ?? []).map { Cheat(id: $0, name: $0, isOn: chosen.contains($0)) }, checked: checked[title])
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        if !anew, checked[title] != nil { return }
        guard !isOffline else { throw .offline }
        fetches += 1
        stored[title] = source[title] ?? [:]
        checked[title] = Date()
    }

    public func turn(_ cheat: Cheat.ID, on isOn: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        guard stored[title]?[build]?.contains(cheat) == true else { throw .notFound }
        if isOn { on[title, default: [:]][build, default: []].insert(cheat) } else { on[title]?[build]?.remove(cheat) }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        stored[title]?[build] == nil ? [] : [LaunchOverlay(entry: "cheats", role: .cheats, location: folder.appendingPathComponent(title.rawValue, isDirectory: true))]
    }
}

/// Shared files in a folder of this device.
public struct FakeSharedFiles: SharedFiles {
    public let root: URL

    public init(root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-shared-\(UUID().uuidString)", isDirectory: true)) {
        self.root = root
    }

    public func folder(_ name: String) async throws(Reason) -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        return folder
    }
}
