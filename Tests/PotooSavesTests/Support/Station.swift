import Foundation
import GRDB
import PotooFakes
import PotooInterface
import PotooPlay
import Testing
@testable import PotooSaves

let game = FakeSamples.lanternValley

actor RecordedDecisions: LaunchDecisions {
    private(set) var questions: [SaveQuestion] = []
    private let choice: SaveChoice?

    init(choosing choice: SaveChoice?) {
        self.choice = choice
    }

    func answer(_ question: SaveQuestion) async -> SaveChoice? {
        questions.append(question)
        return choice
    }

    func proceed(despite warning: Reason) async -> Bool { true }
}

actor SwitchableOverlays: LaunchOverlays {
    static let cheats = LaunchOverlay(entry: "infinite-seeds", role: .cheats, location: URL(fileURLWithPath: "/nonexistent/infinite-seeds"))

    private var current: [LaunchOverlay]

    init(_ overlays: [LaunchOverlay] = []) {
        current = overlays
    }

    func set(_ overlays: [LaunchOverlay]) {
        current = overlays
    }

    func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        current
    }
}

struct Station {
    let fake: FakeDevice
    let cloud: FakeSaveCloud
    let saveDatabase: DatabaseQueue
    let playDatabase: DatabaseQueue
    let overlays: any LaunchOverlays
    let saves: SavesModule
    let sessions: PlaySessionsModule

    init(_ fake: FakeDevice, cloud: FakeSaveCloud, overlays: (any LaunchOverlays)? = nil, saveDatabase: DatabaseQueue? = nil, playDatabase: DatabaseQueue? = nil) throws {
        self.fake = fake
        self.cloud = cloud
        self.saveDatabase = try saveDatabase ?? DatabaseQueue()
        self.playDatabase = try playDatabase ?? DatabaseQueue()
        self.overlays = overlays ?? fake.workshop
        let engine = fake.engine
        saves = try SavesModule(database: self.saveDatabase, device: fake.info.id, cloud: cloud, runtime: { _ in engine }, storage: fake.storage, settings: fake.settings)
        sessions = try PlaySessionsModule(database: self.playDatabase, device: fake.info, parts: PlaySessionsModule.Parts(
            library: fake.library, installer: fake.installer, saves: saves, settings: fake.settings,
            overlays: self.overlays, engines: fake.engines, rooms: fake.rooms
        ))
    }

    func restarted(keepingSaves: Bool = true) throws -> Station {
        try Station(fake, cloud: cloud, overlays: overlays, saveDatabase: keepingSaves ? saveDatabase : DatabaseQueue(), playDatabase: playDatabase)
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
        try await saves.lineage(of: game.title, slot: .primary)
    }

    func snapshots() async -> [SaveSnapshot] {
        await saves.snapshots(of: game.title, slot: .primary)
    }

    func failLineageWrites(_ failing: Bool) async throws {
        try await saveDatabase.write { db in
            try db.execute(sql: failing
                ? "CREATE TEMP TRIGGER refuse_lineage BEFORE INSERT ON saves_lineage BEGIN SELECT RAISE(ABORT, 'refused'); END"
                : "DROP TRIGGER IF EXISTS refuse_lineage")
        }
    }

    static func mac(beside scenario: FakeScenario) async throws -> Station {
        let fake = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        try await fake.installer.prepare(game.title, on: nil)
        await fake.installer.waitUntilIdle(game.title)
        return try Station(fake, cloud: scenario.cloud)
    }
}
