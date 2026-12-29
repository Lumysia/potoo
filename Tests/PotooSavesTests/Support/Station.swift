import Foundation
import GRDB
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooPlay
import Testing
@testable import PotooSaves

let game = FakeSamples.lanternValley

actor RecordedDecisions: LaunchDecisions {
    private(set) var questions: [SaveQuestion] = []
    private(set) var kinds: [SaveKind] = []
    private let choice: SaveChoice?

    init(choosing choice: SaveChoice?) {
        self.choice = choice
    }

    func answer(_ question: SaveQuestion, about kind: SaveKind) async -> SaveChoice? {
        questions.append(question)
        kinds.append(kind)
        return choice
    }

    func proceed(despite warning: Reason) async -> Bool { true }
}

func leaveBeforeHolders(_ entry: SaveLineageEntry, kept: Bool, in db: Database) throws {
    try db.execute(
        sql: "INSERT INTO saves_lineage (id, title, slot, entry, appended, kept) VALUES (?, ?, ?, ?, 0, ?)",
        arguments: [entry.id, entry.title.rawValue, entry.part.rawValue, try Wire.encode(entry), kept]
    )
    try db.execute(sql: "INSERT OR REPLACE INTO saves_current (title, slot, entry) VALUES (?, ?, ?)", arguments: [entry.title.rawValue, entry.part.rawValue, entry.id])
}

struct Station {
    let fake: FakeDevice
    let cloud: FakeSaveCloud
    let player: Player
    let deviceDatabase: DatabaseQueue
    let saveDatabase: DatabaseQueue
    let playDatabase: DatabaseQueue
    let overlays: any LaunchOverlays
    let saves: SavesModule
    let sessions: PlaySessionsModule
    private let others: [Player]

    static let mira = Player(id: "mira", name: "Mira", avatar: PlayerAvatar(animal: "cat", color: "blue"), person: FakeScenario.player)

    init(_ fake: FakeDevice, cloud: FakeSaveCloud, overlays: (any LaunchOverlays)? = nil, player: Player = Station.mira, others: [Player] = [], deviceDatabase: DatabaseQueue? = nil, saveDatabase: DatabaseQueue? = nil, playDatabase: DatabaseQueue? = nil) throws {
        self.fake = fake
        self.cloud = cloud
        self.player = player
        self.others = others
        self.deviceDatabase = try deviceDatabase ?? DatabaseQueue()
        self.saveDatabase = try saveDatabase ?? DatabaseQueue()
        self.playDatabase = try playDatabase ?? DatabaseQueue()
        self.overlays = overlays ?? fake.workshop
        let engine = fake.engine, installer = fake.installer
        let people = Dictionary(uniqueKeysWithValues: ([player] + others).compactMap { player in player.person.map { (player.slot, $0) } })
        saves = try SavesModule(
            database: self.saveDatabase, store: self.deviceDatabase, player: player, device: fake.info.id, cloud: player.person == nil ? nil : cloud, people: { people },
            engine: { title in SavesModule.GameEngine(runtime: engine, build: await installer.state(of: title).current) }, storage: fake.storage, settings: fake.settings
        )
        sessions = try PlaySessionsModule(database: self.playDatabase, device: fake.info, parts: PlaySessionsModule.Parts(
            library: fake.library, installer: fake.installer, saves: saves, settings: fake.settings,
            overlays: [self.overlays], engines: fake.engines, rooms: fake.rooms, players: FakePlayers([player] + others), player: player.id
        ))
    }

    /// The same device after its player linked another identity.
    func linked(to player: Player) throws -> Station {
        try Station(fake, cloud: cloud, overlays: overlays, player: player, others: others, deviceDatabase: deviceDatabase, saveDatabase: saveDatabase, playDatabase: playDatabase)
    }

    func restarted(keepingSaves: Bool = true) throws -> Station {
        try Station(fake, cloud: cloud, overlays: overlays, player: player, others: others, deviceDatabase: keepingSaves ? deviceDatabase : DatabaseQueue(), saveDatabase: saveDatabase, playDatabase: playDatabase)
    }

    @discardableResult
    func play(_ decisions: any LaunchDecisions = RecordedDecisions(choosing: .local), saving data: String? = nil) async throws -> SaveCommit? {
        let id = try await sessions.start(LaunchRequest(title: game.title), decisions: decisions)
        let session = try #require(await fake.engine.session(id))
        await session.becomePlayable()
        var commit: SaveCommit?
        if let data { commit = await session.commitSave(Data(data.utf8)) }
        await session.end(.exited)
        await sessions.waitUntilSettled(id)
        return commit
    }

    func lineage() async throws -> SaveLineage {
        try await saves.lineage(of: game.title, part: .player(.primary))
    }

    func snapshots() async throws -> [SaveSnapshot] {
        try await saves.snapshots(of: game.title, part: .player(.primary))
    }

    func failLineageWrites(_ failing: Bool) async throws {
        try await deviceDatabase.write { db in
            try db.execute(sql: failing
                ? "CREATE TEMP TRIGGER refuse_lineage BEFORE INSERT ON saves_lineage BEGIN SELECT RAISE(ABORT, 'refused'); END"
                : "DROP TRIGGER IF EXISTS refuse_lineage")
        }
    }

    static func withoutTheGame(beside scenario: FakeScenario) async throws -> Station {
        let fake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .iPad, cloud: scenario.cloud, hosts: [scenario.host])
        return try Station(fake, cloud: scenario.cloud)
    }

    static func mac(beside scenario: FakeScenario) async throws -> Station {
        let fake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        try await fake.install(game, like: scenario.device)
        return try Station(fake, cloud: scenario.cloud)
    }
}
