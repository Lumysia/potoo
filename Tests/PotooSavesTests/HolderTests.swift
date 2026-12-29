import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

private let second = UserSlot(rawValue: 2)!
private let mira = SaveOwner.device(of: FakeScenario.player)
private let noor = SaveOwner.device(of: "person-noor")

private struct Shared {
    let scenario: FakeScenario
    let device: DatabaseQueue
    let first: Player
    let other: Player

    init(_ kinds: Set<SaveKind> = [.device], first: PersonRef? = "person-noor", second person: PersonRef? = FakeScenario.player) async throws {
        scenario = try await FakeScenario.standard()
        device = try DatabaseQueue()
        self.first = Self.player("one", first, .primary)
        other = Self.player("two", person, second)
        await scenario.device.engine.setSaveKinds(kinds, of: game.title)
    }

    static func player(_ id: String, _ person: PersonRef?, _ slot: UserSlot) -> Player {
        Player(id: PlayerID(id), name: id, avatar: PlayerAvatar(animal: "hare", color: "green"), person: person, slot: slot)
    }

    func open(_ player: Player, beside others: [Player]? = nil, peers: Set<String> = []) async throws -> Station {
        let station = try Station(scenario.device, cloud: scenario.cloud, player: player, others: others ?? [first, other].filter { $0.id != player.id }, deviceDatabase: device)
        try await station.knows(peers: peers, as: "\(player.id)-here")
        return station
    }
}

private extension Station {
    func day(_ text: String) async throws {
        let asked = RecordedDecisions(choosing: nil)
        let id = try await sessions.start(LaunchRequest(title: game.title), decisions: asked)
        let session = try #require(await fake.engine.session(id))
        await session.becomePlayable()
        await session.commitSave(Data(text.utf8), part: .device)
        await session.end(.exited)
        await sessions.waitUntilSettled(id)
        #expect(await asked.questions.isEmpty)
    }

    func check() async throws -> SaveCheck {
        try await saves.check(game.title, part: .device, expected: nil)
    }

    func backups() async throws -> [Digest] {
        try await saves.snapshots(of: game.title, part: .device).map(\.digest)
    }

    func digests() async throws -> [Digest] {
        try await saves.lineage(of: game.title, part: .device).entries.map(\.digest)
    }
}

@Suite struct HolderTests {
    @Test(arguments: [Set([SaveKind.device]), [.player, .device]])
    func everyIdentityHasItsOwnIslandInEitherSlot(_ kinds: Set<SaveKind>) async throws {
        let shared = try await Shared(kinds)
        for day in 1...2 {
            for (player, owner, name) in [(shared.first, noor, "noor"), (shared.other, mira, "mira")] {
                let station = try await shared.open(player)
                _ = try await station.check()
                #expect(await station.island() == (day == 1 ? nil : "\(name) 1"))
                try await station.day("\(name) \(day)")
                #expect(await station.inCloud(owner) == "\(name) \(day)")
                #expect(try await station.digests() == (1...day).map { FakeDigest.of(Data("\(name) \($0)".utf8)) })
                #expect(try await Set(station.backups()).isSubset(of: (1...day).map { FakeDigest.of(Data("\(name) \($0)".utf8)) }))
            }
        }
    }

    @Test func aPlayerInTheSecondSlotFindsTheIslandOfTheirOtherDevices() async throws {
        let shared = try await Shared()
        let old = OldIsland(days: ["day 1", "day 2"], writer: "tablet", peer: "tablet-peer")
        await old.leave(in: shared.scenario.cloud)
        let station = try await shared.open(shared.other, peers: ["tablet-peer"])
        #expect(try await station.check() == .ready(SaveDecision(choice: .cloud, against: FakeDigest.of(old.data[1]))))
        try await station.day("day 3")
        #expect(await station.inCloud(mira) == "day 3")

        let first = try await shared.open(shared.first, peers: ["noor-peer"])
        #expect(try await first.check() == .ready(SaveDecision(choice: .local)))
        #expect(await first.island() == nil)
        await first.saves.sendWaiting()
        #expect(await first.inCloud(noor) == nil)
    }

    @Test func aDeviceThatOnlyNamesItselfMeansItsFirstPlayer() async throws {
        let shared = try await Shared()
        let old = OldIsland(days: ["day 1", "day 2"], writer: shared.scenario.device.info.id, peer: nil)
        await old.leave(in: shared.scenario.cloud)
        let other = try await shared.open(shared.other)
        #expect(try await other.check() == .ready(SaveDecision(choice: .local)))
        #expect(await other.inCloud(mira) == nil)
        let first = try await shared.open(shared.first)
        try await first.day("day 3")
        #expect(await first.inCloud(noor) == "day 3")
    }

    @Test func aCopySetAsideForSomeoneElseComesToThem() async throws {
        let shared = try await Shared()
        let old = OldIsland(days: ["day 1", "day 2"], writer: "tablet", peer: "tablet-peer")
        await old.leave(in: shared.scenario.cloud)
        await shared.scenario.device.engine.setLocalSave(old.data[1], of: game.title, part: .device)

        let first = try await shared.open(shared.first, peers: ["noor-peer"])
        _ = try await first.check()
        #expect(await first.island() == nil)
        #expect(try await first.backups() == [FakeDigest.of(old.data[1])])

        let other = try await shared.open(shared.other, peers: ["tablet-peer"])
        _ = try await other.check()
        #expect(try await other.backups() == [FakeDigest.of(old.data[1])])
        #expect(try await first.backups().isEmpty)
        try await other.saves.restore(try #require(try await other.saves.snapshots(of: game.title, part: .device).first))
        #expect(await other.island() == "day 2")
    }

    @Test func playersWithoutAnIdentityShareOneIsland() async throws {
        let shared = try await Shared(first: nil, second: nil)
        let first = try await shared.open(shared.first), other = try await shared.open(shared.other)
        try await first.day("day 1")
        #expect(await other.island() == "day 1")
        try await other.day("day 2")
        _ = try await first.check()
        #expect(await first.island() == "day 2")
        #expect(try await first.digests().count == 2)
    }

    @Test func anIslandPlayedWithoutAnIdentityNeverReachesAnothersCloud() async throws {
        let shared = try await Shared(second: nil)
        let first = try await shared.open(shared.first), other = try await shared.open(shared.other)
        try await first.day("noor 1")
        try await other.day("nobody 1")
        await first.saves.sendWaiting()
        #expect(await first.island() == "noor 1")
        #expect(await first.inCloud(noor) == "noor 1")
        #expect(try await first.digests() == [FakeDigest.of(Data("noor 1".utf8))])
    }

    @Test(arguments: [UserSlot.primary, second])
    func aPlayerWhoGetsAnIdentityGoesOnWithACopy(_ slot: UserSlot) async throws {
        let shared = try await Shared(first: nil, second: nil)
        let player = slot == .primary ? shared.first : shared.other, stays = slot == .primary ? shared.other : shared.first
        try await shared.open(player).day("nobody 1")
        var linked = player
        linked.person = FakeScenario.player
        let online = try await shared.open(linked, beside: [stays])
        _ = try await online.check()
        #expect(await online.island() == "nobody 1")
        #expect(await online.inCloud(mira) == "nobody 1")
        try await online.day("mira 2")
        #expect(await online.inCloud(mira) == "mira 2")

        let offline = try await shared.open(stays, beside: [linked])
        _ = try await offline.check()
        #expect(await offline.island() == "nobody 1")
    }

    @Test func anIslandFromBeforeHoldersComesAlongToo() async throws {
        let shared = try await Shared(first: nil, second: nil)
        let data = Data("old day".utf8)
        try SavesTables.deviceMigrator().migrate(shared.device, upTo: "saves.device.v1")
        try await shared.device.write { db in
            try leaveBeforeHolders(SaveLineageEntry(id: "old", title: game.title, part: .device, digest: FakeDigest.of(data), parents: [], device: "phone", gameBuild: nil, at: Date(), origin: .played), kept: true, in: db)
            try db.execute(sql: "INSERT INTO saves_separated (title, player, place) VALUES (?, 'one', 'here')", arguments: [game.title.rawValue])
        }
        await shared.scenario.device.engine.setLocalSave(data, of: game.title, part: .device)
        _ = try await shared.open(shared.first).check()
        var linked = shared.first
        linked.person = FakeScenario.player
        let online = try await shared.open(linked, beside: [shared.other])
        _ = try await online.check()
        #expect(await online.island() == "old day")
    }

    @Test func aPlayerWhoGetsAnIdentityWithAnIslandKeepsBoth() async throws {
        let shared = try await Shared(second: nil)
        try await shared.open(shared.other).day("nobody 1")
        let there = Data("mira 9".utf8)
        await shared.scenario.cloud.serverKeeps(there, version: SaveVersion(digest: FakeDigest.of(there), modified: Date()), of: game.title, owner: mira)
        try await shared.scenario.cloud.append(SaveLineageEntry(id: "mira-9", title: game.title, part: .device, digest: FakeDigest.of(there), parents: [], device: "tablet", gameBuild: nil, at: Date(), origin: .played), owner: mira, by: "tablet")
        var linked = shared.other
        linked.person = FakeScenario.player
        let online = try await shared.open(linked, beside: [shared.first])
        #expect(try await online.check() == .ready(SaveDecision(choice: .cloud, against: FakeDigest.of(there))))
        #expect(try await online.backups() == [FakeDigest.of(Data("nobody 1".utf8))])
        #expect(await online.inCloud(mira) == "mira 9")
    }

    @Test func aPlayerWhoGetsAnIdentityWithAnIslandThatCannotBeReadKeepsTheirs() async throws {
        let shared = try await Shared(second: nil)
        try await shared.open(shared.other).day("nobody 1")
        await shared.scenario.cloud.damageSave(of: game.title, owner: mira)
        var linked = shared.other
        linked.person = FakeScenario.player
        let online = try await shared.open(linked, beside: [shared.first])
        #expect(try await online.check() == .ask(.cloudDamaged(heads: [], offers: [])))
        #expect(await online.island() == nil)
        #expect(try await online.backups() == [FakeDigest.of(Data("nobody 1".utf8))])
    }

    @Test func aNewPlayerStartsWithoutAnyonesIsland() async throws {
        let shared = try await Shared(first: nil)
        try await shared.open(shared.first).day("nobody 1")
        let other = try await shared.open(shared.other)
        _ = try await other.check()
        #expect(await other.island() == nil)
        #expect(try await other.backups().isEmpty)
        #expect(try await other.digests().isEmpty)
    }

    @Test func aCrashedSessionStaysWithWhoPlayedIt() async throws {
        let shared = try await Shared()
        let first = try await shared.open(shared.first), other = try await shared.open(shared.other)
        try await first.day("noor 1")
        guard case .ready(let decision) = try await first.check() else { return #expect(Bool(false)) }
        let plan = try await first.saves.plan(game.title, playing: .primary, decisions: [.device: decision])
        let engine = shared.scenario.device.engine
        let build = try #require(await shared.scenario.device.installer.state(of: game.title).current)
        let session = try await engine.start(SessionPlan(build: build, userSlot: .primary, users: [.primary: SessionUser(name: "Noor")], saves: plan))
        let crashed = try #require(await engine.session(session.id))
        await crashed.becomePlayable()
        await crashed.commitSave(Data("noor 2".utf8), part: .device)
        await crashed.kill()

        await other.sessions.settleUnfinished()
        _ = try await other.check()
        #expect(await other.island() == nil)
        #expect(try await other.digests().isEmpty)
        await other.saves.sendWaiting()
        #expect(await other.inCloud(mira) == nil)
        _ = try await first.check()
        #expect(await first.island() == "noor 2")
        let history = try await first.saves.lineage(of: game.title, part: .device)
        #expect(history.heads.map(\.digest) == [FakeDigest.of(Data("noor 2".utf8))])
        #expect(try await first.backups().contains(FakeDigest.of(Data("noor 2".utf8))))
    }

    @Test func removingAPlayerKeepsTheOthersIslandAndForgetsWhoPlayed() async throws {
        let shared = try await Shared(second: nil)
        let first = try await shared.open(shared.first), other = try await shared.open(shared.other)
        try await first.day("noor 1")
        try await other.day("nobody 1")
        try await other.saves.eraseSaves(of: second)
        let new = try await shared.open(Shared.player("three", FakeScenario.player, second), beside: [shared.first])
        _ = try await new.check()
        #expect(await new.island() == nil)
        _ = try await first.check()
        #expect(await first.island() == "noor 1")
    }

    @Test func historyFromBeforeHoldersIsTheFirstPlayersOnce() async throws {
        let database = try DatabaseQueue()
        try SavesTables.deviceMigrator().migrate(database, upTo: "saves.device.v1")
        let entries = [SavePart.device, .player(.primary), .player(second)].map { part in
            SaveLineageEntry(id: "old-\(part.rawValue)", title: game.title, part: part, digest: "sha256:old", parents: [], device: "phone", gameBuild: nil, at: Date(timeIntervalSince1970: 1_780_000_000), origin: .played)
        }
        try await database.write { db in
            for entry in entries {
                try leaveBeforeHolders(entry, kept: true, in: db)
                try db.execute(
                    sql: "INSERT INTO saves_snapshot (title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, ?, 'commit', 1, '', 'sha256:old', ?, ?, ?)",
                    arguments: [game.title.rawValue, entry.part.rawValue, entry.at, entry.id, entry.id]
                )
            }
        }
        try SavesTables.deviceMigrator().migrate(database)
        try await database.write { (db: Database) throws in
            let first = SaveRows(of: "person-noor"), other = SaveRows(of: FakeScenario.player)
            #expect(try SaveRows.setFirst(first, in: db).holder == first.holder)
            #expect(try SaveRows.setFirst(other, in: db).holder == first.holder)
            for entry in entries {
                let isDevice = entry.part == .device
                #expect(try first.entries(of: game.title, part: entry.part, in: db) == [entry])
                #expect(try first.currentEntry(of: game.title, part: entry.part, in: db) == entry.id)
                #expect(try first.snapshots(of: game.title, part: entry.part, in: db).count == 1)
                #expect(try other.entries(of: game.title, part: entry.part, in: db).isEmpty == isDevice)
                #expect(try other.snapshots(of: game.title, part: entry.part, in: db).isEmpty == isDevice)
            }
            #expect(try first.unappended(for: [:], in: db).count == 3)
            #expect(try other.unappended(for: [:], in: db).count == 2)
        }
    }
}
