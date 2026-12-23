import Foundation
import PotooInterface

/// Cheats held in memory. `source` is what a fetch finds for each game: names per build, from
/// one made-up collection, with `versions` naming builds' version numbers. A draft needs a name
/// and code; any text is code here.
public actor FakeCheatLibrary: CheatLibrary {
    public static let collection = CheatSource(name: "Made-Up Cheats", page: URL(string: "https://example.com/cheats")!)

    public var source: [TitleID: [GameBuildID: [String]]]
    public var versions: [GameBuildID: Int64]
    public var isOffline = false
    public private(set) var fetches = 0
    private var unreadable: Reason?
    private var stored: [TitleID: [GameBuildID: [String]]] = [:]
    private var own: [TitleID: [GameBuildID: [CheatDraft]]] = [:]
    private var on: [TitleID: [GameBuildID: Set<String>]] = [:]
    private var checked: [TitleID: Date] = [:]
    private let folder: URL

    public init(source: [TitleID: [GameBuildID: [String]]] = [:], versions: [GameBuildID: Int64] = [:], folder: URL = URL(fileURLWithPath: "/fake/cheats", isDirectory: true)) {
        self.source = source
        self.versions = versions
        self.folder = folder
    }

    public func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    /// While set, no list can be read and a launch can't take the cheats along.
    public func setUnreadable(_ reason: Reason?) {
        unreadable = reason
    }

    public func cheats(of title: TitleID, build: GameBuildID) async throws(Reason) -> CheatList {
        if let unreadable { throw unreadable }
        let chosen = on[title]?[build] ?? []
        let mine = own[title]?[build] ?? []
        let fromSource = (stored[title]?[build] ?? []).map { name in
            mine.first { $0.name == name }.map { Cheat(id: name, name: name, isOn: chosen.contains(name), isOwn: true, code: $0.code) } ?? Cheat(id: name, name: name, isOn: chosen.contains(name), code: "source code")
        }
        let added = mine.filter { draft in !fromSource.contains { $0.id == draft.name } }.map { Cheat(id: $0.name, name: $0.name, isOn: chosen.contains($0.name), isOwn: true, code: $0.code) }
        let others = (stored[title] ?? [:]).filter { $0.key != build && !$0.value.isEmpty }.keys
            .map { CheatBuild(build: $0, version: versions[$0]) }
            .sorted { ($0.version ?? -1, $0.build.rawValue) > ($1.version ?? -1, $1.build.rawValue) }
        return CheatList(cheats: fromSource + added, checked: checked[title], sources: fromSource.isEmpty ? [] : [Self.collection], otherBuilds: others)
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        if !anew, checked[title] != nil { return }
        guard !isOffline else { throw .offline }
        fetches += 1
        stored[title] = source[title] ?? [:]
        checked[title] = Date()
    }

    public func turn(_ cheat: Cheat.ID, on isOn: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        guard try await cheats(of: title, build: build).cheats.contains(where: { $0.id == cheat }) else { throw .notFound }
        if isOn { on[title, default: [:]][build, default: []].insert(cheat) } else { on[title]?[build]?.remove(cheat) }
    }

    public func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason) {
        guard !draft.name.isEmpty else { throw .cheatNameInvalid }
        guard !draft.code.isEmpty else { throw Reason.cheatCodeInvalid.with(["line": "0"]) }
        let known = try await cheats(of: title, build: build).cheats
        if let replacing, !known.contains(where: { $0.id == replacing }) { throw .notFound }
        guard !known.contains(where: { $0.id == draft.name && $0.id != replacing }) else { throw .cheatNameTaken }
        var mine = own[title]?[build] ?? []
        if let index = mine.firstIndex(where: { $0.name == replacing }) { mine[index] = draft } else { mine.append(draft) }
        own[title, default: [:]][build] = mine
    }

    public func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason) {
        guard own[title]?[build]?.contains(where: { $0.name == cheat }) == true else { throw .notFound }
        own[title]?[build]?.removeAll { $0.name == cheat }
        if stored[title]?[build]?.contains(cheat) != true { on[title]?[build]?.remove(cheat) }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        try await cheats(of: title, build: build).cheats.isEmpty ? [] : [LaunchOverlay(entry: "cheats", role: .cheats, location: folder.appendingPathComponent(title.rawValue, isDirectory: true))]
    }
}
