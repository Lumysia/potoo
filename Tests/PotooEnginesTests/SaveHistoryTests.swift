import EngineStandIns
import Foundation
import GRDB
import PotooFakes
import PotooICloud
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooSaveSync
import PotooSaves
import PotooTestSupport
import Testing

/// iCloud's place, as a folder every bench can reach.
private struct FolderCloud: SaveCloud {
    let cloud: Cloud

    func status() async -> SaveCloudStatus { .available }
    func place(of title: TitleID, people: [UserSlot: PersonRef], device: PersonRef?) async throws(Reason) -> SaveCloudPlace { cloud.place }
    func download(_ title: TitleID, at place: SaveCloudPlace) async throws(Reason) {}
    func titles() async throws(Reason) -> Set<TitleID> { [Bench.title] }
    func append(_ entries: [SaveLineageEntry], of title: TitleID, owner: SaveOwner, by device: DeviceRef) async throws(Reason) {
        for entry in entries { try await HistoryWriter(ICloudFiles()).append(entry, owner: owner, by: device, in: cloud.folder) }
    }
    func mend(_ title: TitleID, by device: DeviceRef) async throws(Reason) { try await HistoryWriter(ICloudFiles()).mend(in: cloud.folder, by: device) }
    func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves? { nil }
    func unownedDeviceSave(of title: TitleID) async throws(Reason) -> UnownedCloudSave? { nil }
    func changes() -> AsyncStream<TitleID> { AsyncStream { $0.finish() } }

    func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage {
        let folder = cloud.folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return SaveLineage(files.compactMap { try? Data(contentsOf: $0) }.flatMap { LineageFile.entries(in: $0, owner: owner, as: part) })
    }
}

/// What a device remembers of its saves, which stays when the app is closed.
private struct Memory {
    let device: DeviceRef
    let own: DatabaseQueue
    let shared: DatabaseQueue
    let storage = FakeStorage()

    init(of device: DeviceRef) throws {
        self.device = device
        own = try DatabaseQueue()
        shared = try DatabaseQueue()
    }

    func remove() { try? FileManager.default.removeItem(at: storage.root) }

    func saves(_ engine: Engine, of bench: Bench, in app: Bench.App, to cloud: Cloud) throws -> SavesModule {
        let game = SavesModule.GameEngine(runtime: app[engine], build: bench[engine].build)
        let ana = Player(id: "ana", name: "Ana", avatar: PlayerAvatar(animal: "cat", color: "blue"), person: "ana")
        return try SavesModule(database: own, store: shared, player: ana, device: device, places: SavePlaces(iCloud: FolderCloud(cloud: cloud)), people: { [.primary: "ana"] }, engine: { _ in game }, platforms: GamePlatforms(), keepers: [game.runtime], storage: storage, settings: nil)
    }
}

/// How the history of a save goes on when the app is closed while the game is played.
@Suite(.serialized, .timeLimit(.minutes(2))) struct SaveHistoryTests {
    private let mine = SavePart.player(.primary)

    @Test(arguments: Engine.allCases) func aSaveMadeAfterTheAppIsGoneIsTakenElsewhereWithoutAQuestion(_ engine: Engine) async throws {
        let mac = try Bench(), other = try Bench(), cloud = try Cloud(), memory = try Memory(of: "mac"), elsewhere = try Memory(of: "pad")
        defer { mac.remove(); other.remove(); cloud.remove(); memory.remove(); elsewhere.remove() }
        var app: Bench.App? = mac.app()
        let plan = try await launch("frame save:day2 go:next save:day3 exit:0", engine, of: mac, in: #require(app), with: memory, cloud)
        let started = try await app?[engine].start(plan)
        for await event in try #require(started).events() where event.commit != nil { break }
        weak let gone: AnyObject? = app?[engine] as AnyObject?
        app = nil
        try await eventually { gone == nil }
        mac[engine].go()
        try await eventually { try await cloud.save() == "day3" }

        let there = other.app(), saves = try elsewhere.saves(engine, of: other, in: there, to: cloud)
        #expect(try await saves.check(Bench.title, part: mine, expected: nil) == .ready(SaveDecision(choice: .cloud, against: NxnativeStandIn.digest(of: "day3"))))
        _ = try await other[engine].play(launch("frame save:day4 exit:0", engine, of: other, in: there, with: elsewhere, cloud), on: there[engine])
        #expect(other[engine].read("loaded") == "day3")

        let again = mac.app(), reopened = try memory.saves(engine, of: mac, in: again, to: cloud)
        try await eventually { await again[engine].runningSessions().isEmpty }
        let sent = try await reopened.lineage(of: Bench.title, part: mine)
        let left = try #require(await again[engine].unsettledSessions().first)
        #expect(try left.commits.map(\.digest) == ["day2", "day3"].map(NxnativeStandIn.digest))
        for commit in left.commits { try await reopened.committed(Bench.title, commit, session: left.session, gameBuild: left.gameBuild) }
        let known = try await reopened.lineage(of: Bench.title, part: mine)
        #expect(known.entries.count == sent.entries.count, "the app adds nothing to what was written while it was closed")
        #expect(try known.heads.map(\.digest) == [NxnativeStandIn.digest(of: "day4")])
        #expect(try await reopened.check(Bench.title, part: mine, expected: nil) == .ready(SaveDecision(choice: .cloud, here: NxnativeStandIn.digest(of: "day3"), against: NxnativeStandIn.digest(of: "day4"))))
    }

    @Test(arguments: Engine.allCases) func theSaveASessionStartsFromIsNotSentBeforeItsHistory(_ engine: Engine) async throws {
        let mac = try Bench(), cloud = try Cloud(), memory = try Memory(of: "mac"), app = mac.app()
        defer { mac.remove(); cloud.remove(); memory.remove() }
        try await mac.put("day2", in: app)
        let folder = cloud.folder.appendingPathComponent(LineageFile.folderName, isDirectory: true), file = folder.appendingPathComponent("mac.lineage")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"format\":\"potoo.save-lineage\",\"version\":3}\n".utf8).write(to: file)
        let digest = try NxnativeStandIn.digest(of: "day2"), saves = try memory.saves(engine, of: mac, in: app, to: cloud)
        func plan() async throws -> SessionPlan {
            try await mac[engine].plan("frame exit:0", saves: saves.plan(Bench.title, playing: .primary, decisions: [mine: SaveDecision(choice: .local, here: digest)]))
        }
        _ = try await mac[engine].play(plan(), on: app[engine])
        #expect(try await cloud.save() == nil)

        let next = try await plan()
        try FileManager.default.removeItem(at: file)
        _ = try await mac[engine].play(next, on: app[engine])
        #expect(try await cloud.save() == "day2")
        #expect(LineageFile.entries(in: try Data(contentsOf: file), owner: .person("ana"), as: mine).map(\.digest).contains(digest))
    }

    private func launch(_ steps: String, _ engine: Engine, of bench: Bench, in app: Bench.App, with memory: Memory, _ cloud: Cloud) async throws -> SessionPlan {
        let saves = try memory.saves(engine, of: bench, in: app, to: cloud)
        guard case .ready(let decision) = try await saves.check(Bench.title, part: mine, expected: nil) else { throw Reason.unexpected }
        return try await bench[engine].plan(steps, saves: saves.plan(Bench.title, playing: .primary, decisions: [mine: decision]))
    }
}
