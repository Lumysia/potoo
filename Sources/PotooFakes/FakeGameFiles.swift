import Foundation
import PotooInterface

/// Reads files whose text is `title kind version name`, the kind being `game`, `update` or `add-on`.
public struct FakeGamePreparer: GamePreparer {
    private struct Said {
        var title: TitleID
        var kind: String
        var version: Int64
        var name: String

        init?(_ file: URL) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let words = text.split(separator: " ", maxSplits: 3).map(String.init)
            guard words.count == 4, let version = Int64(words[2]) else { return nil }
            (title, kind, self.version, name) = (TitleID(words[0]), words[1], version, words[3])
        }
    }

    public var offer: EngineOffer
    public let fileEndings: Set<String> = ["game"]

    public init(offer: EngineOffer = EngineOffer(traits: FakeSamples.engine, versions: [EngineVersion(name: "1.0", commit: "c1")], current: "c1")) {
        self.offer = offer
    }

    public static func write(_ title: TitleID, _ kind: String, version: Int64, name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(name) \(version).game")
        try Data("\(title.rawValue) \(kind) \(version) \(name)".utf8).write(to: file)
        return file
    }

    public func title(of file: URL) async throws(Reason) -> TitleID? { Said(file)?.title }

    public func prepare(_ files: [PickedFile], onto installed: InstalledBuild?, in folder: URL) async throws(Reason) -> PreparedGame {
        let read = files.compactMap { file in Said(file.url).map { (file: file, said: $0) } }
        guard let first = read.first else { throw .malformed }
        let base = read.first { $0.said.kind == "game" }, update = read.first { $0.said.kind == "update" }, addOns = read.filter { $0.said.kind == "add-on" }
        if base == nil, installed == nil { throw Reason.gameFileNeedsGame.with(["file": first.file.url.lastPathComponent]) }
        let kept = (installed?.artifact.chunks ?? []).filter { $0.role == .gameData ? base == nil : $0.role == .dlc || update == nil }
        var covers: [String: URL] = [:]
        if let base {
            let cover = folder.appending(path: "cover.png")
            do { try Data("cover of \(base.said.name)".utf8).write(to: cover) } catch { throw Reason(error) }
            covers["en"] = cover
        }
        return PreparedGame(
            title: first.said.title, name: base.map { LocalizedText(["en": $0.said.name]) } ?? LocalizedText([:]), gameBuild: GameBuildID("\(first.said.version)"),
            base: base?.file.digest, update: update?.file.digest ?? installed?.contents?.update,
            version: update?.said.version ?? installed?.contents?.version?.number ?? base?.said.version ?? 0,
            addOns: (installed?.contents?.addOns ?? []) + addOns.map { HostGame.Content(digest: $0.file.digest, name: LocalizedText(["en": $0.said.name])) },
            covers: covers,
            parts: kept.map { PreparedPart(role: $0.role, source: .installed($0), path: $0.digest.rawValue) }
                + read.map { file, said in PreparedPart(role: said.kind == "game" ? .gameData : said.kind == "update" ? .rules : .dlc, source: .file(file.url), path: file.digest.rawValue) }
        )
    }

    public func engineData(for parts: [(part: PreparedPart, chunk: Chunk)]) throws(Reason) -> Data { try Wire.encode(parts.map(\.part.path)) }
}

/// Takes any file as one of the games it was given, by the file's name.
public actor FakeGameFiles: GameFiles {
    public nonisolated let fileEndings: Set<String> = ["game"]
    private let games: [String: HostGame]
    private let world: FakeWorld
    private let person: PersonRef
    private let client: FakeBuildServiceClient

    public init(_ games: [String: HostGame], in world: FakeWorld, client: FakeBuildServiceClient, person: PersonRef = FakeScenario.player) {
        self.games = games
        self.person = person
        self.world = world
        self.client = client
    }

    public func add(_ files: [URL]) async throws(Reason) -> PersonRef {
        guard let file = files.first else { throw .notFound }
        guard let game = games[file.lastPathComponent] else { throw Reason.gameFileUnknown.with(["file": file.lastPathComponent]) }
        let id = PersonRef.pickedFiles(UUID().uuidString)
        let host = FakeBuildHost(id: id, name: "", world: world, catalog: FakeSamples.catalog(of: [game]))
        await world.befriend(person, id)
        try await host.publish(to: [person])
        await client.attach(host)
        return id
    }
}
