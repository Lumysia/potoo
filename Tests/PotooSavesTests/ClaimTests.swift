import BurrowCore
import BurrowFake
import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

private let mira = SaveOwner.device(of: FakeScenario.player)
private let noor = Player(id: "noor", name: "Noor", avatar: PlayerAvatar(animal: "hare", color: "green"), person: "person-noor")
private let hers = SaveOwner.device(of: "person-noor")

struct OldIsland {
    let days: [String]
    let writer: DeviceRef
    let peer: String?

    var data: [Data] { days.map { Data($0.utf8) } }

    var history: [SaveLineageEntry] {
        data.enumerated().map { number, day in
            SaveLineageEntry(id: "island-\(number)", title: game.title, part: .device, digest: FakeDigest.of(day), parents: number == 0 ? [] : ["island-\(number - 1)"],
                             device: writer, peer: number == 0 ? nil : peer, gameBuild: "build", at: Date(timeIntervalSince1970: 1_780_000_000 + Double(number)), origin: number == 0 ? .converted : .played)
        }
    }

    func leave(in cloud: FakeSaveCloud) async {
        await cloud.setUnownedDevice(data.last!, of: game.title, history: history)
    }
}

extension Station {
    func island() async -> String? {
        await fake.engine.localSaveData(of: game.title, part: .device).map { String(decoding: $0, as: UTF8.self) }
    }

    func inCloud(_ owner: SaveOwner) async -> String? {
        await cloud.stored(game.title, owner: owner).map { String(decoding: $0.data, as: UTF8.self) }
    }

    @MainActor func knows(peers: Set<String>, as own: String = "this-peer") async throws {
        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await saves.connect(burrow.burrow.data, as: own) { peers.contains($0) }
    }

    static func another(_ player: Player, beside scenario: PotooFakes.FakeScenario) async throws -> Station {
        let fake = try await mac(beside: scenario).fake
        return try Station(fake, cloud: scenario.cloud, player: player)
    }
}

@Suite struct ClaimTests {
    @Test func whatAnotherDeviceWroteIsNeverWrittenIntoItsFile() async throws {
        let scenario = try await FakeScenario.standard(), phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        let old = OldIsland(days: ["day 1", "day 2"], writer: "old-mac", peer: "this-peer")
        await old.leave(in: scenario.cloud)
        try await phone.knows(peers: [])
        func file(of device: DeviceRef) async -> [String] { await scenario.cloud.lineageFile(of: device, game.title, owner: mira).map(\.id) }
        _ = try await phone.saves.check(game.title, part: .device, expected: nil)
        #expect(await file(of: phone.fake.info.id) == old.history.map(\.id))
        await scenario.cloud.damageHistory(of: game.title, by: phone.fake.info.id)
        _ = try await phone.saves.check(game.title, part: .device, expected: nil)
        #expect(await Set(file(of: phone.fake.info.id)) == Set(old.history.map(\.id)))
        #expect(await file(of: "old-mac").isEmpty)
    }

    @Test(arguments: [Set([SaveKind.device]), [.player, .device]])
    func twoPeopleOnOneCloudNeverMeetEachOthersIsland(_ kinds: Set<SaveKind>) async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let duo = try await Station.another(noor, beside: scenario)
        for station in [phone, duo] { await station.fake.engine.setSaveKinds(kinds, of: game.title) }

        func play(_ station: Station, _ day: String) async throws {
            let asked = RecordedDecisions(choosing: nil)
            let id = try await station.sessions.start(LaunchRequest(title: game.title), decisions: asked)
            let session = try #require(await station.fake.engine.session(id))
            await session.becomePlayable()
            await session.commitSave(Data(day.utf8), part: .device)
            await session.end(.exited)
            await station.sessions.waitUntilSettled(id)
            #expect(await asked.questions.isEmpty)
        }
        try await play(phone, "mira 1")
        #expect(await duo.island() == nil)
        try await play(duo, "noor 1")
        try await play(phone, "mira 2")
        #expect(await phone.island() == "mira 2")
        #expect(await duo.island() == "noor 1")
        #expect(await phone.inCloud(mira) == "mira 2")
        #expect(await phone.inCloud(hers) == "noor 1")
        #expect(try await duo.saves.lineage(of: game.title, part: .device).entries.count == 1)
    }

    @Test func theDeviceThatBeganTheIslandGoesOnWithIt() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        let old = OldIsland(days: ["day 1", "day 2"], writer: scenario.device.info.id, peer: nil)
        await old.leave(in: scenario.cloud)
        await phone.fake.engine.setLocalSave(old.data[1], of: game.title, part: .device)

        let asked = RecordedDecisions(choosing: nil)
        let commit = try #require(try await phone.play(asked, saving: "day 3"))
        #expect(await asked.questions.isEmpty)
        #expect(await phone.inCloud(mira) == "day 3")
        let history = try await phone.saves.lineage(of: game.title, part: .device)
        #expect(history.heads.map(\.digest) == [commit.digest])
        #expect(history.heads.first?.parents == ["island-1"])
        #expect(await scenario.cloud.unownedDevice(of: game.title) == old.data[1])
    }

    @Test func anotherOfOnesDevicesTakesTheIslandAlong() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        await phone.fake.engine.setSaveKinds([.device], of: game.title)
        try await phone.knows(peers: ["tablet-peer"])
        await OldIsland(days: ["day 1", "day 2"], writer: "tablet", peer: "tablet-peer").leave(in: scenario.cloud)

        let asked = RecordedDecisions(choosing: nil)
        try await phone.play(asked)
        #expect(await asked.questions.isEmpty)
        #expect(await phone.island() == "day 2")
        #expect(await phone.inCloud(mira) == "day 2")
    }

    @Test func someoneElsesIslandIsPutAsideAndTheirsStays() async throws {
        let scenario = try await FakeScenario.standard()
        let duo = try Station(scenario.device, cloud: scenario.cloud, player: noor)
        await duo.fake.engine.setSaveKinds([.device], of: game.title)
        try await duo.knows(peers: ["noor-peer"])
        let old = OldIsland(days: ["day 1", "day 2"], writer: "tablet", peer: "tablet-peer")
        await old.leave(in: scenario.cloud)
        await duo.fake.engine.setLocalSave(old.data[1], of: game.title, part: .device)

        let asked = RecordedDecisions(choosing: nil)
        try await duo.play(asked)
        #expect(await asked.questions.isEmpty)
        #expect(await duo.island() == nil)
        #expect(await duo.inCloud(hers) == nil)
        #expect(try await duo.saves.snapshots(of: game.title, part: .device).map(\.digest) == [FakeDigest.of(old.data[1])])
        #expect(await scenario.cloud.unownedDevice(of: game.title) == old.data[1])

        try await duo.play(asked, saving: "noor 1")
        #expect(await asked.questions.isEmpty)
        #expect(await duo.inCloud(hers) == "noor 1")
        #expect(await scenario.cloud.unownedDevice(of: game.title) == old.data[1])
    }

    @Test func anIslandPlayedOnHereIsNeverPutAside() async throws {
        let scenario = try await FakeScenario.standard()
        let duo = try Station(scenario.device, cloud: scenario.cloud, player: noor)
        await duo.fake.engine.setSaveKinds([.device], of: game.title)
        try await duo.knows(peers: [])
        await scenario.cloud.setStatus(.signedOut)
        try await duo.play(RecordedDecisions(choosing: .offline), saving: "noor 1")
        await scenario.cloud.setStatus(.available(account: "fake-account"))
        await OldIsland(days: ["day 1", "noor 1"], writer: "tablet", peer: "tablet-peer").leave(in: scenario.cloud)

        let asked = RecordedDecisions(choosing: nil)
        try await duo.play(asked)
        #expect(await asked.questions.isEmpty)
        #expect(await duo.island() == "noor 1")
        #expect(await duo.inCloud(hers) == "noor 1")
    }

    @Test func anIslandNobodyCanBeToldForStaysUntilOneOfTheDevicesClaimsIt() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        for station in [phone, mac] {
            await station.fake.engine.setSaveKinds([.device], of: game.title)
            try await station.knows(peers: [])
        }
        let old = OldIsland(days: ["day 1", "day 2"], writer: mac.fake.info.id, peer: nil)
        await old.leave(in: scenario.cloud)
        await phone.fake.engine.setLocalSave(old.data[0], of: game.title, part: .device)

        let left = RecordedDecisions(choosing: nil)
        await #expect(throws: Reason.cancelled) { try await phone.play(left) }
        #expect(await left.questions.count == 1)
        #expect(await phone.island() == "day 1")
        #expect(await phone.inCloud(mira) == nil)

        try await mac.play(RecordedDecisions(choosing: nil))
        let asked = RecordedDecisions(choosing: nil)
        try await phone.play(asked)
        #expect(await asked.questions.isEmpty)
        #expect(await phone.island() == "day 2")
    }
}
