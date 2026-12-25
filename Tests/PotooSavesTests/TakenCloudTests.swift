import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSaves

@Suite struct TakenCloudTests {
    private static let ines = Player(id: "ines", name: "Ines", avatar: PlayerAvatar(animal: "hare", color: "green"), person: "person-ines", slot: UserSlot(rawValue: 2)!)
    private static let part = SavePart.player(ines.slot)

    private struct Home {
        let scenario: FakeScenario
        let phone: Station
        let mac: Station

        var engine: FakeEngineRuntime { phone.fake.engine }

        /// Ines played A here and went on to B on the Mac; only the cloud has B.
        init() async throws {
            scenario = try await FakeScenario.standard()
            phone = try Station(scenario.device, cloud: scenario.cloud, others: [TakenCloudTests.ines])
            let hers = try Station(scenario.device, cloud: scenario.cloud, player: TakenCloudTests.ines, others: [Station.mira], deviceDatabase: phone.deviceDatabase)
            try await hers.play(saving: "Ines A")
            let device = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
            try await device.install(game, like: scenario.device)
            mac = try Station(device, cloud: scenario.cloud, player: TakenCloudTests.ines)
            try await mac.play()
            try await mac.play(saving: "Ines B")
        }

        func current() async throws -> Digest? {
            let entry = try await phone.deviceDatabase.read { db in try SaveRows(of: phone.player.person).currentEntry(of: game.title, part: TakenCloudTests.part, in: db) }
            return try await phone.saves.lineage(of: game.title, part: TakenCloudTests.part).entries.first { $0.id == entry }?.digest
        }

        func local() async -> String? {
            await engine.localSaveData(of: game.title, part: TakenCloudTests.part).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    private func digest(_ text: String) -> Digest { FakeDigest.of(Data(text.utf8)) }

    @Test func anotherPlayersCloudSaveIsRecordedOnceItIsInPlace() async throws {
        let home = try await Home()
        try await home.phone.play()
        #expect(await home.local() == "Ines B")
        #expect(try await home.current() == digest("Ines B"))
    }

    @Test func aCloudSaveThatCantBeFetchedLeavesTheOneHereRecorded() async throws {
        let home = try await Home()
        await home.engine.onCloudExport { () throws(Reason) in throw .cloudUnavailable }
        try await home.phone.play()
        #expect(await home.local() == "Ines A")
        #expect(try await home.current() == digest("Ines A"))
    }

    @Test func aCloudSaveThatChangesMeanwhileIsNotTaken() async throws {
        let home = try await Home()
        let mac = home.mac, engine = home.engine
        await engine.onCloudExport { () throws(Reason) in
            await engine.onCloudExport(nil)
            do { try await mac.play(saving: "Ines C") } catch { throw Reason(error) }
        }
        try await home.phone.play()
        #expect(await home.local() == "Ines A")
        #expect(try await home.current() == digest("Ines A"))
    }

    @Test func theSaveInPlaceIsTheOneRecordedAtEveryStart() async throws {
        let home = try await Home()
        #expect(try await home.current() == digest("Ines A"))
        try await home.phone.play()
        await home.engine.setLocalSave(Data("Ines A".utf8), of: game.title, part: Self.part)
        await home.scenario.cloud.setStatus(.signedOut)
        try await home.phone.play(RecordedDecisions(choosing: .offline))
        #expect(try await home.current() == digest("Ines A"))
    }

    @Test func thePlayersOwnCloudSaveIsRecordedOnceItIsInPlace() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = try Station(scenario.device, cloud: scenario.cloud)
        let mac = try await Station.mac(beside: scenario)
        try await phone.play(saving: "harvest A")
        try await mac.play()
        try await mac.play(saving: "harvest B")
        await phone.fake.engine.onCloudExport { () throws(Reason) in throw .cloudUnavailable }
        await #expect(throws: Reason.cloudUnavailable) { try await phone.play() }
        await phone.fake.engine.onCloudExport(nil)
        let entry = try await phone.deviceDatabase.read { db in try SaveRows(of: phone.player.person).currentEntry(of: game.title, part: .player(.primary), in: db) }
        #expect(try await phone.lineage().entries.first { $0.id == entry }?.digest == digest("harvest A"))
        try await phone.play()
        #expect(await phone.fake.engine.localSaveData(of: game.title) == Data("harvest B".utf8))
    }
}
