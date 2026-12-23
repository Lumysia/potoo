import Foundation
import PotooInterface

/// An amiibo collection and catalog held in memory. `source` is what a fetch finds; a file
/// named `*.bin` is an amiibo.
public actor FakeAmiiboLibrary: AmiiboLibrary {
    public var source: [AmiiboFigure]
    public var uses: [TitleID: Set<AmiiboFigure.ID>]
    private var figures: [AmiiboFigure] = []
    private var stored: [StoredAmiibo] = []
    private var checked: Date?
    private var isOffline = false
    private let folder: URL

    public init(source: [AmiiboFigure] = [], uses: [TitleID: Set<AmiiboFigure.ID>] = [:], folder: URL = URL(fileURLWithPath: "/fake/amiibo", isDirectory: true)) {
        self.source = source
        self.uses = uses
        self.folder = folder
    }

    public func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    public func collection() async throws(Reason) -> [StoredAmiibo] {
        stored
    }

    public func catalog(for title: TitleID?) async -> AmiiboCatalog {
        let games = figures.isEmpty ? [] : uses.keys.map { AmiiboGame(id: $0, name: "Game \($0.rawValue.suffix(4))") }.sorted { $0.name < $1.name }
        return AmiiboCatalog(figures: figures, forGame: title.flatMap { uses[$0] } ?? [], games: games, checked: checked)
    }

    public func fetchCatalog(anew: Bool) async throws(Reason) {
        if !anew, checked != nil { return }
        guard !isOffline else { throw .offline }
        figures = source.sorted { $0.name < $1.name }
        checked = Date()
    }

    public func add(_ figure: AmiiboFigure.ID) async throws(Reason) -> StoredAmiibo {
        if let known = stored.first(where: { $0.figure?.id == figure }) { return known }
        guard let found = figures.first(where: { $0.id == figure }) else { throw .notFound }
        let amiibo = StoredAmiibo(id: "\(found.name).bin", name: found.name, file: folder.appendingPathComponent("\(found.name).bin"), figure: found)
        stored.insert(amiibo, at: 0)
        return amiibo
    }

    public func add(file: URL) async throws(Reason) -> StoredAmiibo {
        guard file.pathExtension == "bin" else { throw .notAmiibo }
        let amiibo = StoredAmiibo(id: file.lastPathComponent, name: file.deletingPathExtension().lastPathComponent, file: folder.appendingPathComponent(file.lastPathComponent))
        stored.removeAll { $0.id == amiibo.id }
        stored.insert(amiibo, at: 0)
        return amiibo
    }

    public func remove(_ amiibo: StoredAmiibo.ID) async throws(Reason) {
        stored.removeAll { $0.id == amiibo }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        [LaunchOverlay(entry: "amiibo", role: .amiibo, location: folder)]
    }

    public func used(_ amiibo: StoredAmiibo.ID) async {
        guard let index = stored.firstIndex(where: { $0.id == amiibo }) else { return }
        stored.insert(stored.remove(at: index), at: 0)
    }
}
